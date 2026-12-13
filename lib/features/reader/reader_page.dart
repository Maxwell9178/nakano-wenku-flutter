import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/models/book.dart';
import '../../core/models/chapter.dart';
import '../../core/models/reading_preferences.dart';
import '../../core/settings/app_settings.dart';
import '../../core/services/book_repository.dart';
import '../../core/services/bookmark_repository.dart';
import '../../core/services/chapter_repository.dart';
import '../../core/services/quote_repository.dart';
import '../../core/services/reading_preferences_repository.dart';
import '../../core/services/reading_stats_repository.dart';
import '../../core/services/reading_position_repository.dart';
import '../../core/services/reading_time_service.dart';
import '../../core/services/user_profile_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/image_picker_helper.dart';
import '../../core/widgets/frosted_glass.dart';
import '../../core/widgets/glass_dialog.dart';
import '../../core/widgets/glass_input.dart';
import '../../core/widgets/grid_background.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/page_top_bar.dart';
import '../../core/widgets/placeholder_panel.dart';
import '../../core/widgets/pressable_scale.dart';
import '../../core/widgets/thin_divider.dart';
import 'reader_controller.dart';
import 'widgets/finished_share_card.dart';
import 'widgets/reader_background.dart';
import 'widgets/reader_settings_sheet.dart';
import 'widgets/reader_sidebar.dart';

/// 阅读页。
///
/// 设计要点：
/// * 默认「向下流式滚动」，可在阅读设置里切换成「左右分页」；
/// * 滚动过程的进度更新不触发整页重建，百分比由 [ValueNotifier] 单独驱动；
/// * 沉浸模式只隐藏侧边条与文字控件，正文与偏好全部保留；
/// * 章节定位用 [GlobalKey] + [Scrollable.ensureVisible]，不依赖固定行高估算。
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.book,
    this.chapterIndex = 0,
    this.chapterTitle,
  });

  final Book book;
  final int chapterIndex;
  final String? chapterTitle;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  static const Duration _turnDuration = Duration(milliseconds: 340);

  ReaderController? _controller;
  final ScrollController _scroll = ScrollController();
  final GlobalKey _listAreaKey = GlobalKey();

  /// 每章标题所在位置的 key，用于章节定位。
  final List<GlobalKey> _chapterKeys = <GlobalKey>[];

  /// 每章正文末尾的 key，用于「本章节已读完了哦！」提示。
  final List<GlobalKey> _chapterEndKeys = <GlobalKey>[];
  final Set<int> _reportedEndings = <int>{};

  PageController? _pages;
  List<_ReaderSlice> _slices = const <_ReaderSlice>[];
  String _sliceSignature = '';
  int _pageIndex = 0;

  bool _immersive = false;
  bool _loaded = false;

  bool _positionSyncQueued = false;

  /// 是否由「目录 / 章节列表」明确指定章节进入：这类进入只停在章首。
  bool _explicitEntry = false;

  /// 某一章累计停留超过这个时长，才把阅读进度「定」在这里。
  ///
  /// 之前是 1 分钟，结果是「读了半分钟就退出」这类最常见的情况全部不记，
  /// 用户回头再进又从头开始 —— 观感就是「阅读记忆时灵时不灵」。
  /// 8 秒足够区分「真的在读」和「手指滑过去看了一眼」，
  /// 又能覆盖绝大部分短时间阅读。
  static const Duration _dwellThreshold = Duration(seconds: 8);
  final Map<int, int> _dwellMs = <int, int>{};
  int _dwellChapter = -1;
  DateTime _dwellSince = DateTime.now();

  /// 最近一次成功测量的阅读位置，退出 / 切后台时用它落盘。
  ReadingAnchor? _lastAnchor;
  DateTime _lastCommitAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _anchorTimer;

  /// 精确续读用的锚点仓库（章节 + 章内字符偏移）。
  ReadingPositionRepository? _positions;

  /// 正文字体（来自全局设置）。在 build 里统一读一次，
  /// 避免每段文字各自 watch 造成整章重建。
  String? _fontFamily;

  /// 章节分段缓存：`_paragraphsOf` 每次都要对整章正文跑一遍正则 + 拼缓冲，
  /// 一章几千字还好，但滚动时控制器一 notify 就会重建整段列表，
  /// 几十章来回切就是「滚一下卡三下」的元凶。这里按章节号缓存结果。
  final Map<int, _ParagraphEntry> _paragraphCache = <int, _ParagraphEntry>{};

  /// 章节整块 Widget 缓存。
  ///
  /// 控制器 notify（换章、进度的内存更新）会让整个页面重建；如果每章都
  /// 重新 new 一遍 Column + 几十个 Text，一帧就是几百个 Widget。
  /// 复用**同一个 Widget 实例**时 Flutter 的 `Element.updateChild` 会直接
  /// 短路（`identical` 检查），连布局都不会重做，滚动就顺了。
  final Map<int, _ChunkEntry> _chunkCache = <int, _ChunkEntry>{};
  String _chunkStampValue = '';

  /// 当前视口附近的章节游标。
  ///
  /// 之前每次探测都从第 0 章扫到最后一章，一本书 300 章就是 300 次
  /// GlobalKey 查找 / localToGlobal；滚动时节流间隔一到就要扫三遍。
  /// 改成「从上次的位置往两边走」，正常阅读每帧只量 1~2 章。
  int _chapterCursor = 0;

  /// 首次定位是否已完成。没完成前用一层底色盖住正文：
  /// 续读要先按全书比例粗跳、再等目标章挂载后精确落位，
  /// 中间那几帧如果露出来，用户看到的就是「抽搐好几下」。
  bool _positioned = false;
  Timer? _positionTimer;

  /// 还原阶段：粗跳 → 等目标章挂载 → 精确落位 → 确认停稳。
  ///
  /// 之前每一帧都无条件重新计算并 jumpTo，列表的 `maxScrollExtent`
  /// 会在懒构建过程中不断变大，于是同一帧算出不同的落点，来回推几次
  /// 就是用户说的「有时乱跳」。现在只在误差超过阈值时落一次，
  /// 并且必须连续几帧「落点不动 + 总长不变」才算定位完成。
  int _restoreBudget = 0;
  int _restoreStableFrames = 0;
  double _restoreLastExtent = -1;

  /// 定位完成后的观察期内不写锚点。
  ///
  /// 内嵌图片是异步解码的，解码完成那一刻正文会整体变高，刚才量出来的
  /// 「章内第几个字」就已经错了。这时候写盘，下次进来就会跳到错的地方。
  bool _restoreLocked = true;
  Timer? _pinTimer;
  Timer? _pinReleaseTimer;
  int _pinChapter = -1;
  double _pinRatio = 0;

  /// 底部那条进度细线的数值（0~1）。
  ///
  /// 单独用 [ValueNotifier] 驱动：滚动时每帧都在变，走 controller 的
  /// notifyListeners 会把整页正文重建一遍，只为一个 2px 的线不划算。
  final ValueNotifier<double> _progressLine = ValueNotifier<double>(0);

  /// 章节名同步的最小间隔：滚动很快时不必每帧都去量 RenderBox。
  static const Duration _chapterSyncInterval = Duration(milliseconds: 120);
  DateTime _lastChapterSync = DateTime.fromMillisecondsSinceEpoch(0);

  String? _hint;
  Timer? _hintTimer;

  /// 阅读时长累加：进入阅读页开始计时，每 30 秒与退出时各结算一次。
  ReadingStatsRepository? _readingStats;
  DateTime? _sessionStart;
  Timer? _timeFlushTimer;

  /// 单本书累计阅读时长（榜单排序与详情页展示的数据源）。
  ReadingTimeService? _readingTime;
  BookmarkRepository? _bookmarks;

  /// 分页模式下淡入 / 无动画时使用的当前页序号。
  int _fadeIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_handleScroll);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startReadingClock();
      _readingTime?.start(widget.book.number);
      return;
    }
    _flushReadingSeconds();
    _readingTime?.flush();
    _commitReadingAnchor();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) {
      return;
    }
    _controller = ReaderController(
      books: context.read<BookRepository>(),
      chapterRepository: context.read<ChapterRepository>(),
      preferencesRepository: context.read<ReadingPreferencesRepository>(),
      quoteRepository: context.read<QuoteRepository>(),
      positions: context.read<ReadingPositionRepository>(),
      book: widget.book,
      initialChapterIndex: widget.chapterIndex,
    );
    _readingStats = context.read<ReadingStatsRepository>();
    _readingTime = context.read<ReadingTimeService>();
    _bookmarks = context.read<BookmarkRepository>();
    _positions = context.read<ReadingPositionRepository>();
    // 从目录 / 详情页章节列表点进来的属于「明确指定章节」，
    // 这种进入方式必须停在该章开头，绝不能再按上次进度把用户拽回去。
    _explicitEntry = widget.chapterIndex > 0 ||
        (widget.chapterTitle != null && widget.chapterTitle!.trim().isNotEmpty);
    _readingTime?.start(widget.book.number);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return;
    }
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    await controller.load(darkTheme: dark);
    if (!mounted) {
      return;
    }
    _ensureChapterKeys(controller.chapterCount);
    // 进入即开始计时这一章：累计满 1 分钟才允许把进度定在这里。
    _switchDwell(controller.currentChapter);
    setState(() => _loaded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restorePosition());
    // 兜底：定位链路万一卡住（章节迟迟没挂载 / 排版超长），
    // 最多盖 1.5 秒就把正文放出来，不能让用户对着挡板干等。
    _positionTimer?.cancel();
    _positionTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || _positioned) {
        return;
      }
      setState(() => _positioned = true);
      _releaseAnchorLock();
    });
    _startReadingClock();
  }

  /// 累计到某一章上的阅读时长（毫秒）。
  ///
  /// 用「累计毫秒」而不是单个时间戳：滚动时顶部章节会在相邻两章之间抖动，
  /// 时间戳被反复重置就永远攒不满 1 分钟 —— 那正是「记不住进度」的主因。
  int _dwellFor(int chapter) {
    int ms = _dwellMs[chapter] ?? 0;
    if (chapter == _dwellChapter) {
      ms += DateTime.now().difference(_dwellSince).inMilliseconds;
    }
    return ms;
  }

  /// 这一章是否已经累计读够 1 分钟。
  bool _dwellMet(int chapter) =>
      _dwellFor(chapter) >= _dwellThreshold.inMilliseconds;

  /// 切换当前章节的计时。
  void _switchDwell(int chapter) {
    if (chapter == _dwellChapter) {
      return;
    }
    final DateTime now = DateTime.now();
    if (_dwellChapter >= 0) {
      _dwellMs[_dwellChapter] = (_dwellMs[_dwellChapter] ?? 0) +
          now.difference(_dwellSince).inMilliseconds;
    }
    _dwellChapter = chapter;
    _dwellSince = now;
  }

  /// 测量当前视口对应的位置：第几章 + 章内第几个字。
  ///
  /// 量不出来（章节还没布局 / 正在跳转）时返回 null，调用方退回最近一次
  /// 成功测量的位置，避免把「章首」当成测量结果写进去。
  ReadingAnchor? _measureAnchor({double probeRatio = 0}) {
    final ReaderController? controller = _controller;
    if (controller == null || controller.chapterCount <= 0) {
      return null;
    }
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      final List<_ReaderSlice> slices = _slices;
      if (slices.isEmpty) {
        return null;
      }
      final int index = _pageIndex.clamp(0, slices.length - 1);
      final int chapter = slices[index].chapterIndex;
      int chars = 0;
      for (int i = index - 1;
          i >= 0 && slices[i].chapterIndex == chapter;
          i--) {
        chars += slices[i].text.length;
      }
      return ReadingAnchor(chapter: chapter, chars: chars);
    }
    final RenderBox? area = _listRenderBox();
    if (area == null || !_scroll.hasClients) {
      return null;
    }
    // 章节自己按几何位置找：探测线落在哪一章，就是哪一章。
    // 不再依赖 controller.currentChapter —— 它经常滞后，之前把
    // 「计时」和「锚点」都挂到了错误的章节上。
    final int total = controller.chapterCount;
    final int chapter = _probeChapter(area, area.size.height * probeRatio);
    if (chapter < 0) {
      return null;
    }
    _chapterCursor = chapter;
    final double? chapterTop = _chapterTop(chapter, area);
    if (chapterTop == null) {
      return null;
    }
    final double? next = chapter + 1 < total
        ? _chapterTop(chapter + 1, area)
        : _chapterEndBottom(chapter, area);
    final double height = (next == null || next - chapterTop <= 1)
        ? area.size.height
        : next - chapterTop;
    final double ratio = ((area.size.height * probeRatio - chapterTop) / height)
        .clamp(0.0, 1.0)
        .toDouble();
    final int words = controller.chapterWords(chapter);
    return ReadingAnchor(chapter: chapter, chars: (ratio * words).round());
  }

  /// 找出「探测线（视口顶部往下 probe 像素）所在的那一章」。
  ///
  /// 从 [_chapterCursor] 出发向两边走，正常滚动只量 1~2 个 RenderBox。
  /// 游标失效（章节未挂载，例如一次甩出去几十章）时先按滚动比例猜一个
  /// 起点再走，仍然只做局部测量，不会退化成全量扫描。
  int _probeChapter(RenderBox area, double probe) {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return -1;
    }
    final int total = controller.chapterCount;
    if (total <= 0) {
      return -1;
    }
    int cursor = _chapterCursor.clamp(0, total - 1);
    if (_chapterTop(cursor, area) == null) {
      final ScrollPosition position = _scroll.position;
      final double fraction = position.maxScrollExtent <= 0
          ? 0
          : (position.pixels / position.maxScrollExtent)
              .clamp(0.0, 1.0)
              .toDouble();
      cursor = (fraction * (total - 1)).round().clamp(0, total - 1);
    }
    // 往上收敛：跳过所有「还没到探测线」的章。
    int index = cursor;
    double? top = _chapterTop(index, area);
    int guard = 0;
    while ((top == null || top > probe) && index > 0 && guard++ < 400) {
      index--;
      top = _chapterTop(index, area);
    }
    if (top == null) {
      return -1;
    }
    // 再往下推进到「探测线之上最后一个章」，一次甩出去几十章也能跟上。
    guard = 0;
    while (index + 1 < total && guard++ < 400) {
      final double? below = _chapterTop(index + 1, area);
      if (below == null || below > probe) {
        break;
      }
      index++;
    }
    return index;
  }

  /// 滚动 / 翻页后把当前位置记在内存里（不写盘，开销可以忽略）。
  ///
  /// 只要这一章已经读满 1 分钟，就每 4 秒把锚点落一次盘：这样即使
  /// 退出时 RenderBox 已经销毁、测量失败，磁盘上也already 存着
  /// 最近一次准确的「第几章 + 第几个字」。
  void _rememberAnchor({ReadingAnchor? anchor, double probeRatio = 0}) {
    // 定位 / 观察期内排版还在变（图片解码、字体测量），
    // 这时候量出来的「第几章第几个字」是错的，写进去下次就跳到错位置。
    if (_restoreLocked) {
      return;
    }
    final ReadingAnchor? measured =
        anchor ?? _measureAnchor(probeRatio: probeRatio);
    if (measured == null) {
      return;
    }
    _lastAnchor = measured;
    // 停留计时跟着「实际看到的那一章」走：之前只跟着顶部章节名走，
    // 滚动后章节名识别失败时计时仍挂在第 1 章上，于是「读了一分钟
    // 却永远只记第 1 章」。
    _switchDwell(measured.chapter);
    final DateTime now = DateTime.now();
    if (!_dwellMet(measured.chapter)) {
      return;
    }
    if (now.difference(_lastCommitAt) < const Duration(seconds: 4)) {
      return;
    }
    _lastCommitAt = now;
    _commitReadingAnchor();
  }

  /// 落盘：只有「这一章累计读满 1 分钟」才写，避免翻到别章看一眼就改进度。
  ///
  /// 写入三件事：精确锚点（章节 + 章内字符）、书架用的章内比例、整本进度。
  void _commitReadingAnchor({bool force = false}) {
    final ReaderController? controller = _controller;
    final ReadingPositionRepository? positions = _positions;
    if (controller == null || positions == null || !_loaded) {
      return;
    }
    if (controller.chapterCount <= 0) {
      return;
    }
    if (_restoreLocked && !force) {
      return;
    }
    ReadingAnchor? measured;
    try {
      measured = _measureAnchor();
    } catch (_) {
      // 退出过程中 RenderBox 可能已经销毁，退回最近一次测量结果。
      measured = null;
    }
    ReadingAnchor? anchor = measured ?? _lastAnchor;
    if (anchor == null && _dwellMet(_dwellChapter)) {
      // 连一次测量都没成功（例如用户刚进来立刻退出）：至少记下当前章节。
      anchor = ReadingAnchor(chapter: _dwellChapter, chars: 0);
    }
    if (anchor == null) {
      return;
    }
    final int chapter = anchor.chapter.clamp(0, controller.chapterCount - 1);
    if (!force && !_dwellMet(chapter)) {
      return;
    }
    _lastCommitAt = DateTime.now();
    final int words = controller.chapterWords(chapter);
    final double inChapter =
        words <= 0 ? 0 : (anchor.chars / words).clamp(0.0, 1.0).toDouble();
    positions.saveAnchor(
      controller.book.number,
      ReadingAnchor(chapter: chapter, chars: anchor.chars),
    );
    controller.recordChapterPosition(chapter, inChapter);
    controller.commitProgress(
      (chapter + inChapter) / controller.chapterCount,
      chapterIndex: chapter,
    );
  }

  /// 开始累计本次阅读时长。
  void _startReadingClock() {
    _sessionStart = DateTime.now();
    // 每 15 秒兜底写一次锚点：用户直接划掉应用（dispose 不会执行）时，
    // 磁盘上仍然留着最近一次的「第几章 + 章内位置」。
    _anchorTimer?.cancel();
    _anchorTimer = Timer.periodic(const Duration(seconds: 15), (Timer timer) {
      _rememberAnchor();
      _commitReadingAnchor();
    });
    _timeFlushTimer?.cancel();
    _timeFlushTimer = Timer.periodic(
      const Duration(seconds: 30),
      (Timer timer) => _flushReadingSeconds(),
    );
  }

  /// 把上次结算到现在的时间写进统计，然后重新开始计时。
  void _flushReadingSeconds() {
    final DateTime? start = _sessionStart;
    if (start == null) {
      return;
    }
    final DateTime now = DateTime.now();
    final int seconds = now.difference(start).inSeconds;
    _sessionStart = now;
    if (seconds <= 0) {
      return;
    }
    _readingStats?.addReadingSeconds(seconds);
    // 顺带把这一段阅读时长写进书籍记录：排行榜 / 雷达图不用等退出才更新。
    // checkpoint 会保留计时状态，不会打断当前会话。
    unawaited(_readingTime?.checkpoint() ?? Future<void>.value());
  }

  @override
  void dispose() {
    // 退出时把当前位置定格成精确锚点。
    // 只要这一轮成功量到过落点，就以 force 写入：定位观察期（约 1 秒）
    // 会挡住普通写入，用户「进去看一眼就走」时也能记住位置。
    _commitReadingAnchor(force: _lastAnchor != null);
    // 进度与锚点是分开写的：这里必须再冲一次，否则 commitProgress 的
    // 900ms 防抖会随页面销毁一起被取消，磁盘上的 progress 永远停在旧值
    // （详情页就会显示「上次读到第 1 章」）。
    final ReaderController? controller = _controller;
    if (controller != null) {
      unawaited(controller.flushProgress());
    }
    _flushReadingSeconds();
    _readingTime?.flush();
    _timeFlushTimer?.cancel();
    _anchorTimer?.cancel();
    _positionTimer?.cancel();
    _pinTimer?.cancel();
    _pinReleaseTimer?.cancel();
    _hintTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _scroll.removeListener(_handleScroll);
    _scroll.dispose();
    _progressLine.dispose();
    _pages?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- 数据同步

  void _ensureChapterKeys(int count) {
    while (_chapterKeys.length < count) {
      _chapterKeys.add(GlobalKey());
      _chapterEndKeys.add(GlobalKey());
    }
    while (_chapterKeys.length > count) {
      _chapterKeys.removeLast();
      _chapterEndKeys.removeLast();
    }
  }

  /// 恢复上次读到的地方：按「章节 + 章内字符偏移」精确还原。
  ///
  /// 只存整本书百分比不够用：百分比在不同字号 / 边距下对应的文字不同，
  /// 续读就会跳到别的段落。锚点存的是「第几章的第几个字」，
  /// 配合本章实测高度换算成像素，能把上次那一行重新顶到屏幕顶部。
  Future<void> _restorePosition() async {
    final ReaderController? controller = _controller;
    if (controller == null || !mounted) {
      return;
    }
    // 明确指定章节进入（目录 / 详情页章节列表）：只停在该章开头。
    if (_explicitEntry) {
      final int chapter = widget.chapterIndex;
      if (chapter < 0 || chapter >= controller.chapterCount) {
        _markPositioned();
        _releaseAnchorLock();
        return;
      }
      if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
        _syncPageToChapter(chapter);
      } else {
        _jumpToChapter(chapter, animate: false);
      }
      _markPositioned();
      _releaseAnchorLock();
      return;
    }
    final ReadingAnchor? anchor =
        await _positions?.loadAnchor(controller.book.number);
    if (!mounted) {
      return;
    }
    if (anchor != null) {
      // 优先用「章内像素比例」：它是按实际排版测出来的，字号 / 边距
      // 不变时能把上次那一行原样顶回屏幕顶部；缺这个数据才退回字符比例。
      _beginRestore(
        anchor,
        ratio: controller.chapterPosition(anchor.chapter),
      );
      return;
    }
    // 老数据兜底：只有章节 + 章内比例可用。
    final int chapter = controller.chapterCount <= 0
        ? 0
        : controller.currentChapter.clamp(0, controller.chapterCount - 1);
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      _syncPageToChapter(chapter);
      _markPositioned();
      _releaseAnchorLock();
      return;
    }
    _beginRestore(
      ReadingAnchor(chapter: chapter, chars: 0),
      ratio: controller.chapterPosition(chapter),
    );
  }

  /// 还原最多推进多少帧：长书跳到很远的章节要等列表把它构建出来。
  static const int _maxRestoreFrames = 120;

  /// 落点容差：小于这个像素差就认为已经到位，不再推。
  static const double _restoreTolerance = 1.5;

  /// 启动一次定位。整个定位只有这一条推进链路，
  /// 不再出现「逐帧递归 + 每帧 jumpTo」那种互相打架的多条路径。
  void _beginRestore(ReadingAnchor anchor, {double? ratio}) {
    _restoreBudget = _maxRestoreFrames;
    _restoreStableFrames = 0;
    _restoreLastExtent = -1;
    _restoreLocked = true;
    _pinTimer?.cancel();
    _pinReleaseTimer?.cancel();
    _restoreStep(anchor, ratio);
  }

  void _scheduleRestoreStep(ReadingAnchor anchor, double? ratio) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _restoreStep(anchor, ratio);
    });
  }

  void _restoreStep(ReadingAnchor anchor, double? ratio) {
    if (!mounted) {
      return;
    }
    final ReaderController? controller = _controller;
    if (controller == null || controller.chapterCount <= 0) {
      _markPositioned();
      _releaseAnchorLock();
      return;
    }
    final int chapter = anchor.chapter.clamp(0, controller.chapterCount - 1);
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      if (_slices.isEmpty) {
        if (_restoreBudget-- <= 0) {
          _markPositioned();
          _releaseAnchorLock();
          return;
        }
        _scheduleRestoreStep(anchor, ratio);
        return;
      }
      _syncPageToAnchor(chapter, anchor.chars);
      _markPositioned();
      _releaseAnchorLock();
      return;
    }
    if (_restoreBudget-- <= 0) {
      // 收敛超时：接受当前结果，撤掉挡板，不再继续微调。
      controller.setCurrentChapter(chapter);
      _markPositioned();
      _releaseAnchorLock();
      return;
    }
    if (!_scroll.hasClients) {
      _scheduleRestoreStep(anchor, ratio);
      return;
    }
    final ScrollPosition position = _scroll.position;
    final RenderBox? area = _listRenderBox();
    if (area == null) {
      _scheduleRestoreStep(anchor, ratio);
      return;
    }
    final int words = controller.chapterWords(chapter);
    final double inChapter = ratio != null && ratio > 0.001
        ? ratio.clamp(0.0, 1.0).toDouble()
        : (words <= 0
            ? 0.0
            : (anchor.chars / words).clamp(0.0, 1.0).toDouble());

    final double? top = _chapterTop(chapter, area);
    if (top == null) {
      // 目标章还没挂载（离上次位置很远）：先按全文累计字数粗跳，
      // 把它带进列表缓存区。误差约一章 —— 章节标题、细线、页脚这些
      // 与字数无关的高度不参与比例换算；下一帧就能走精确分支。
      final int totalWords = controller.totalWords;
      final int before = _wordsBefore(controller, chapter);
      final double fraction = totalWords <= 0
          ? 0
          : ((before + inChapter * words) / totalWords)
              .clamp(0.0, 1.0)
              .toDouble();
      final double contentHeight =
          position.maxScrollExtent + position.viewportDimension;
      final double coarse = (fraction * contentHeight)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - coarse).abs() > 4) {
        position.jumpTo(coarse);
      }
      controller.setCurrentChapter(chapter);
      _scheduleRestoreStep(anchor, ratio);
      return;
    }

    // 目标章已挂载 → 精确落位。
    final double? next = chapter + 1 < controller.chapterCount
        ? _chapterTop(chapter + 1, area)
        : _chapterEndBottom(chapter, area);
    final double height =
        (next == null || next - top <= 1) ? area.size.height : next - top;
    final double desired = (position.pixels + top + height * inChapter)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    final double drift = (position.pixels - desired).abs();
    if (drift > _restoreTolerance) {
      position.jumpTo(desired);
      _restoreStableFrames = 0;
      _restoreLastExtent = position.maxScrollExtent;
      _scheduleRestoreStep(anchor, ratio);
      return;
    }
    // 落点已经在容差内：还要确认排版真的停了。
    // 懒构建会把新的章节塞进缓存区，`maxScrollExtent` 跟着变大，
    // 这时「落点正确」只是暂时的 —— 早一帧撤板，用户就会看到内容
    // 自己滑动一下。所以再等「总长连续几帧不变」。
    final double extent = position.maxScrollExtent;
    if ((extent - _restoreLastExtent).abs() > 0.5) {
      _restoreLastExtent = extent;
      _restoreStableFrames = 0;
      _scheduleRestoreStep(anchor, ratio);
      return;
    }
    _restoreStableFrames++;
    if (_restoreStableFrames < 3) {
      _scheduleRestoreStep(anchor, ratio);
      return;
    }
    controller.setCurrentChapter(chapter);
    _chapterCursor = chapter;
    _markPositioned();
    _beginPin(chapter, inChapter);
  }

  /// 定位完成后的观察期。
  ///
  /// 图片解码完成、字体测量完成都会让正文变高，刚才顶在屏幕上的那一行
  /// 会被推走 —— 用户看到的就是「进来好好的，一秒后自己跳一下」。
  /// 这段时间内每 90ms 校验一次落点，漂了就静默拉回；用户一旦手动滚动
  /// 就立刻停止干预，绝不跟手指抢。
  void _beginPin(int chapter, double ratio) {
    _pinTimer?.cancel();
    _pinReleaseTimer?.cancel();
    _pinChapter = chapter;
    _pinRatio = ratio;
    _restoreLocked = true;
    _pinTimer = Timer.periodic(const Duration(milliseconds: 90), (Timer timer) {
      if (!mounted || _pinChapter < 0) {
        timer.cancel();
        return;
      }
      final ReaderController? controller = _controller;
      if (controller == null || !_scroll.hasClients) {
        return;
      }
      final ScrollPosition position = _scroll.position;
      // 手指在拖 / 惯性在滚：用户接管了，立刻退出观察期。
      if (position.userScrollDirection != ScrollDirection.idle) {
        timer.cancel();
        _pinChapter = -1;
        _releaseAnchorLock();
        return;
      }
      final RenderBox? area = _listRenderBox();
      if (area == null) {
        return;
      }
      final double? top = _chapterTop(_pinChapter, area);
      if (top == null) {
        return;
      }
      final double? next = _pinChapter + 1 < controller.chapterCount
          ? _chapterTop(_pinChapter + 1, area)
          : _chapterEndBottom(_pinChapter, area);
      final double height =
          (next == null || next - top <= 1) ? area.size.height : next - top;
      final double desired = (position.pixels + top + height * _pinRatio)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      // 死区放大到 12px：小抖动交给用户眼睛忽略，避免每帧都在推。
      if ((position.pixels - desired).abs() > 12) {
        position.jumpTo(desired);
      }
    });
    _pinReleaseTimer = Timer(const Duration(milliseconds: 1100), () {
      _pinTimer?.cancel();
      _pinChapter = -1;
      if (!mounted) {
        return;
      }
      _releaseAnchorLock();
      _syncReadingPosition();
    });
  }

  /// 观察期结束，允许把位置写盘。
  void _releaseAnchorLock() {
    _pinReleaseTimer?.cancel();
    if (!_restoreLocked) {
      return;
    }
    _restoreLocked = false;
  }

  /// 定位完成 → 撤掉正文挡板。
  ///
  /// 用 postFrame 而不是立刻 setState：粗跳 → 精确落位之间要等一两帧，
  /// 提前撤板就会让用户看见那几次位移（「抽搐好多下」就是这么来的）。
  void _markPositioned() {
    _positionTimer?.cancel();
    if (_positioned) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _positioned) {
        return;
      }
      setState(() => _positioned = true);
    });
  }

  /// 分页模式：把锚点换算成页码。
  void _syncPageToAnchor(int chapter, int chars) {
    final List<_ReaderSlice> slices = _slices;
    if (slices.isEmpty) {
      _syncPageToChapter(chapter);
      return;
    }
    int index = -1;
    int running = 0;
    int currentChapter = -1;
    for (int i = 0; i < slices.length; i++) {
      if (slices[i].chapterIndex != currentChapter) {
        currentChapter = slices[i].chapterIndex;
        running = 0;
      }
      if (currentChapter == chapter) {
        final int length = slices[i].text.length;
        if (index < 0) {
          index = i;
        }
        if (chars < running + length) {
          index = i;
          break;
        }
        running += length;
      }
      if (currentChapter > chapter) {
        break;
      }
    }
    if (index < 0) {
      _syncPageToChapter(chapter);
      return;
    }
    _jumpToPage(index);
  }

  /// 滚动时更新进度。
  ///
  /// 进度直接取「滚动偏移 / 可滚动总长」：
  /// 读到最底部就是精确的 100%，不依赖章节高度的估算，
  /// 也不会出现「读完只显示 90%」。章节名同步按 ~120ms 节流，
  /// 不再每帧遍历所有章节的 RenderBox（那是卡顿的主要来源）。
  void _handleScroll() {
    final ReaderController? controller = _controller;
    if (controller == null || !_scroll.hasClients) {
      return;
    }

    // 底部进度线先跟着滚动偏移走：这一步只写一个 ValueNotifier，
    // 不需要等 RenderBox 测量，也不触发整页重建。
    final double maxExtent = _scroll.position.maxScrollExtent;
    _progressLine.value = maxExtent <= 0
        ? 1
        : (_scroll.position.pixels / maxExtent).clamp(0.0, 1.0).toDouble();

    // 用户手动滚动 / 惯性滚动 → 立刻结束定位观察期，
    // 让位置记录马上恢复，也让观察期不再跟手指抢滚动位置。
    if (_pinChapter >= 0 &&
        _scroll.position.userScrollDirection != ScrollDirection.idle) {
      _pinTimer?.cancel();
      _pinChapter = -1;
      _releaseAnchorLock();
    }

    // 章节名同步、章节末提示要读 RenderBox，节流到 ~120ms。
    if (_positionSyncQueued) {
      return;
    }
    if (DateTime.now().difference(_lastChapterSync) < _chapterSyncInterval) {
      return;
    }
    _positionSyncQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionSyncQueued = false;
      _lastChapterSync = DateTime.now();
      if (!mounted) {
        return;
      }
      _syncReadingPosition();
      _detectChapterEnding();
    });
  }

  /// 找出视口顶部附近的章节，只服务「顶部章节名」与章节末提示。
  void _syncReadingPosition() {
    final ReaderController? controller = _controller;
    final RenderBox? area = _listRenderBox();
    if (controller == null || area == null) {
      return;
    }
    // 只量一次：探测线取视口 28% 处（人眼实际在看的行），
    // 拿到的锚点同时喂给章节名和锚点记忆，不再各扫一遍。
    final double probe = area.size.height * 0.28;
    final ReadingAnchor? anchor = _measureAnchor(probeRatio: 0.28);
    if (anchor == null) {
      return;
    }
    final int candidate = anchor.chapter;
    if (candidate != controller.currentChapter) {
      // 换章瞬间：先用「离开前最后一次测量」结算上一章（没读满 1 分钟
      // 不会写盘），再切计时并把当前章节换成新的。
      _commitReadingAnchor();
      _switchDwell(candidate);
      controller.setCurrentChapter(candidate);
      _lastAnchor = null;
    }
    // 位置只在内存里更新；写盘发生在「本章累计读满 1 分钟」后的
    // 换章 / 切后台 / 退出，避免翻到末尾看两眼就把进度带跑。
    _rememberAnchor(anchor: anchor, probeRatio: probe / area.size.height);
  }

  void _detectChapterEnding() {
    final ReaderController? controller = _controller;
    final RenderBox? area = _listRenderBox();
    if (controller == null || area == null) {
      return;
    }
    final double bottomLimit = area.size.height - 34;
    // 同样只看当前章与下一章，避免每帧遍历全部章节。
    final int total = controller.chapterCount;
    for (int i = controller.currentChapter;
        i < math.min(total, controller.currentChapter + 2);
        i++) {
      if (_reportedEndings.contains(i)) {
        continue;
      }
      final double? bottom = _chapterEndBottom(i, area);
      if (bottom == null) {
        continue;
      }
      if (bottom <= bottomLimit) {
        _reportedEndings.add(i);
        if (i == controller.currentChapter) {
          _showHint('本章节已读完了哦！');
        }
      }
    }
  }

  RenderBox? _listRenderBox() {
    final BuildContext? context = _listAreaKey.currentContext;
    if (context == null) {
      return null;
    }
    final RenderObject? object = context.findRenderObject();
    return object is RenderBox ? object : null;
  }

  double? _chapterTop(int index, RenderBox area) {
    if (index < 0 || index >= _chapterKeys.length) {
      return null;
    }
    final BuildContext? context = _chapterKeys[index].currentContext;
    if (context == null) {
      return null;
    }
    final RenderObject? object = context.findRenderObject();
    if (object is! RenderBox) {
      return null;
    }
    return object.localToGlobal(Offset.zero, ancestor: area).dy;
  }

  double? _chapterEndBottom(int index, RenderBox area) {
    if (index < 0 || index >= _chapterEndKeys.length) {
      return null;
    }
    final BuildContext? context = _chapterEndKeys[index].currentContext;
    if (context == null) {
      return null;
    }
    final RenderObject? object = context.findRenderObject();
    if (object is! RenderBox) {
      return null;
    }
    final Offset top = object.localToGlobal(Offset.zero, ancestor: area);
    return top.dy + object.size.height;
  }

  // ---------------------------------------------------------------- 章节跳转

  /// 「前面 N 章一共多少字」的前缀和缓存。
  ///
  /// 粗跳章节时要按字数占比估算滚动位置，几千章的书每帧现算一次
  /// 会把主线程拖住；章节数不变时这份表一直可用。
  List<int>? _prefixWords;
  int _prefixWordsCount = -1;

  int _wordsBefore(ReaderController controller, int chapter) {
    final int count = controller.chapterCount;
    if (_prefixWords == null || _prefixWordsCount != count) {
      final List<int> prefix = List<int>.filled(count + 1, 0);
      int sum = 0;
      for (int i = 0; i < count; i++) {
        prefix[i] = sum;
        sum += controller.chapterWords(i);
      }
      prefix[count] = sum;
      _prefixWords = prefix;
      _prefixWordsCount = count;
    }
    final int index = chapter.clamp(0, count);
    return _prefixWords![index];
  }

  void _jumpToChapter(int index, {bool animate = true, int attempts = 40}) {
    final ReaderController? controller = _controller;
    if (controller == null || !_scroll.hasClients || attempts <= 0) {
      return;
    }
    final int target = index.clamp(0, math.max(0, controller.chapterCount - 1));
    final BuildContext? context = target < _chapterKeys.length
        ? _chapterKeys[target].currentContext
        : null;
    if (context != null) {
      _chapterCursor = target;
      Scrollable.ensureVisible(
        context,
        alignment: 0,
        duration: animate ? _turnDuration : Duration.zero,
        curve: Curves.easeOutCubic,
      );
      // 动画还没走完就进观察期会把动画打断，所以等翻页时长之后再接管：
      // 之后只要没有手指介入，就由观察期把章节钉在顶部，
      // 图片 / 字体异步测量把正文撑高也不会让这一章跑偏。
      Future<void>.delayed(_turnDuration, () {
        if (!mounted || _pinChapter == target) {
          return;
        }
        _beginPin(target, 0);
      });
      return;
    }

    // 目标章还没挂载：按「前面章节的字数占比」粗跳（章节有长有短，
    // 均匀估算会点第 5 章落在第 3 章），下一帧目标章进入缓存区后
    // 再走上面的 ensureVisible 精确对位。
    final int totalWords = controller.totalWords;
    final int before = _wordsBefore(controller, target);
    final double fraction =
        totalWords <= 0 ? 0 : (before / totalWords).clamp(0.0, 1.0).toDouble();
    final ScrollPosition position = _scroll.position;
    final double contentHeight =
        position.maxScrollExtent + position.viewportDimension;
    final double targetPixel = (fraction * contentHeight)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    // 粗跳阶段一律瞬时跳：此时目标章还没挂载，动画只会和下一帧的
    // 递归对位互相打断，看起来就是「跳一下、停一下、再跳一下」。
    // 动画留给目标章真正挂载后的那一次 ensureVisible。
    if ((position.pixels - targetPixel).abs() > 8) {
      _scroll.jumpTo(targetPixel);
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _jumpToChapter(target, animate: animate, attempts: attempts - 1),
    );
  }

  void _goToChapter(int index) {
    final ReaderController? controller = _controller;
    if (controller == null || controller.chapterCount == 0) {
      return;
    }
    final int target = index.clamp(0, controller.chapterCount - 1);
    controller.setCurrentChapter(target);
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      _syncPageToChapter(target, animate: true);
    } else {
      _jumpToChapter(target);
    }
  }

  void _syncPageToChapter(int chapterIndex, {bool animate = false}) {
    final PageController? pages = _pages;
    if (pages == null || !pages.hasClients) {
      return;
    }
    final int index = _slices.indexWhere(
      (_ReaderSlice slice) => slice.chapterIndex == chapterIndex,
    );
    if (index < 0) {
      return;
    }
    if (animate) {
      pages.animateToPage(index,
          duration: _turnDuration, curve: Curves.easeOutCubic);
    } else if (index != _pageIndex) {
      pages.jumpToPage(index);
    }
    _pageIndex = index;
    _syncPagedProgress(index);
  }

  /// 分页模式下把「第几页」翻译成整本书的进度。
  ///
  /// 只在 onPageChanged 里写进度会导致「章节名已经变了、百分比还在原位」，
  /// 所以所有会改页码的入口（点击翻页、目录跳转、续读还原）都走这里。
  void _syncPagedProgress(int index) {
    final ReaderController? controller = _controller;
    if (controller == null || _slices.isEmpty) {
      return;
    }
    final _ReaderSlice slice = _slices[index];
    controller.setCurrentChapter(slice.chapterIndex);
    _pageIndex = index;
    // 每翻一页就刷新整本书进度：改字号 / 边距触发 _ensureSlices 重排时，
    // 会按这个进度重新定位，不再跳回入口位置。
    int walked = 0;
    for (int i = 0; i <= index; i++) {
      walked += _slices[i].text.length;
    }
    final double ratio =
        (walked / controller.totalWords).clamp(0.0, 1.0).toDouble();
    controller.previewProgress(ratio);
    _progressLine.value = ratio;
    _rememberAnchor();
  }

  /// 直接跳到第 index 页（续读还原用）。
  void _jumpToPage(int index) {
    if (_slices.isEmpty) {
      return;
    }
    final int target = index.clamp(0, _slices.length - 1);
    final PageController? pages = _pages;
    if (pages != null && pages.hasClients) {
      pages.jumpToPage(target);
    }
    _pageIndex = target;
    _syncPagedProgress(target);
  }

  // ---------------------------------------------------------------- 交互动作

  void _handleTapUp(TapUpDetails details) {
    final ReadingPreferences? prefs = _controller?.preferences;
    if (prefs == null || !prefs.tapToTurnPage) {
      return;
    }
    final double width = MediaQuery.of(context).size.width;
    _turnPage(forward: details.localPosition.dx >= width * 0.32);
  }

  void _turnPage({required bool forward}) {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return;
    }
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      // 淡入 / 无动画 / PageView 还没挂载时都不走 PageView，直接切页序号。
      final bool usePageView =
          controller.preferences.turnAnimation == ReaderTurnAnimation.slide &&
              _pages != null &&
              _pages!.hasClients;
      if (!usePageView) {
        if (forward) {
          if (_pageIndex + 1 < _slices.length) {
            _setFadeIndex(_pageIndex + 1);
          } else {
            _showHint('已经是最后一页了');
          }
        } else if (_pageIndex > 0) {
          _setFadeIndex(_pageIndex - 1);
        } else {
          _showHint('已经是第一页了');
        }
        return;
      }
      final PageController pages = _pages!;
      if (forward) {
        if (_pageIndex + 1 < _slices.length) {
          _pageIndex += 1;
          _syncPagedProgress(_pageIndex);
          pages.nextPage(duration: _turnDuration, curve: Curves.easeOutCubic);
        } else {
          _showHint('已经是最后一页了');
        }
      } else if (_pageIndex > 0) {
        _pageIndex -= 1;
        _syncPagedProgress(_pageIndex);
        pages.previousPage(duration: _turnDuration, curve: Curves.easeOutCubic);
      } else {
        _showHint('已经是第一页了');
      }
      return;
    }
    if (!_scroll.hasClients) {
      return;
    }
    final ScrollPosition position = _scroll.position;
    final double delta = position.viewportDimension * 0.82;
    final double target = (position.pixels + (forward ? delta : -delta))
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    _scroll.animateTo(target,
        duration: _turnDuration, curve: Curves.easeOutCubic);
  }

  /// 淡入 / 无动画模式下的翻页。
  void _setFadeIndex(int index) {
    if (index < 0 || index >= _slices.length) {
      return;
    }
    setState(() {
      _fadeIndex = index;
      _pageIndex = index;
    });
    _syncPagedProgress(index);
    if (index == _slices.length - 1) {
      _showHint('本章节已读完了哦！');
    }
  }

  void _toggleImmersive() {
    HapticFeedback.lightImpact();
    setState(() => _immersive = !_immersive);
  }

  void _showHint(String message) {
    _hintTimer?.cancel();
    setState(() => _hint = message);
    _hintTimer = Timer(const Duration(milliseconds: 1900), () {
      if (!mounted) {
        return;
      }
      setState(() => _hint = null);
    });
  }

  // ---------------------------------------------------------------- 设置与弹窗

  Future<void> _openSettings() async {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext context) {
        return ReaderSettingsSheet(
          preferences: controller.preferences,
          backgroundId: controller.backgroundId,
          backgrounds: controller.allBackgrounds,
          onPreferencesChanged: (ReadingPreferences prefs) {
            _applyPreferences(controller, prefs);
          },
          onBackgroundSelected: (String id) {
            controller.selectBackground(id);
          },
          onImportBackground: () async {
            final String? path = await pickImagePath(prefix: 'reader_bg');
            if (path == null) {
              return null;
            }
            return controller.importBackground(path);
          },
          onRemoveBackground: (String id) async {
            await controller.removeBackground(id);
          },
        );
      },
    );
  }

  Future<void> _applyPreferences(
    ReaderController controller,
    ReadingPreferences prefs,
  ) async {
    final ReaderPageMode previous = controller.preferences.pageMode;
    await controller.applyPreferences(prefs);
    if (!mounted) {
      return;
    }
    setState(() {});
    if (previous == prefs.pageMode) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (prefs.pageMode == ReaderPageMode.horizontal) {
        _syncPageToChapter(controller.currentChapter);
      } else {
        _jumpToChapter(controller.currentChapter);
      }
    });
  }

  Future<void> _openCatalog() async {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return;
    }
    final Brightness brightness = Theme.of(context).brightness;
    final int? selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext context) {
        return FrostedGlass(
          borderRadius: 26,
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.66,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      '目录',
                      style:
                          AppTypography.chineseTitle(brightness, fontSize: 17),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'CONTENTS',
                      style: AppTypography.englishLabel(brightness,
                              fontSize: 8.4)
                          .copyWith(color: AppColors.textTertiary(brightness)),
                    ),
                    const Spacer(),
                    PressableScale(
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: AppColors.textSecondary(brightness),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ThinDivider(thickness: 0.7),
                const SizedBox(height: 4),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: controller.chapterCount,
                    itemBuilder: (BuildContext context, int index) {
                      return _CatalogRow(
                        index: index,
                        title: controller.chapters[index].title,
                        selected: index == controller.currentChapter,
                        onTap: () => Navigator.of(context).pop(index),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null) {
      _goToChapter(selected);
    }
  }

  Future<void> _handleLongPress() async {
    final ReadingPreferences? prefs = _controller?.preferences;
    if (prefs == null || !prefs.longPressMenu) {
      return;
    }
    await showGlassDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return GlassDialogCard(
          title: '阅读菜单',
          english: 'READING MENU',
          message: '选择要执行的操作',
          actions: <Widget>[
            GlassDialogButton(
              label: '目录',
              onTap: () {
                Navigator.of(context).pop();
                _openCatalog();
              },
            ),
            GlassDialogButton(
              label: '添加书签',
              onTap: () {
                Navigator.of(context).pop();
                _addBookmark();
              },
            ),
            GlassDialogButton(
              label: '阅读设置',
              onTap: () {
                Navigator.of(context).pop();
                _openSettings();
              },
            ),
            GlassDialogButton(
              label: _immersive ? '退出沉浸模式' : '进入沉浸模式',
              primary: true,
              onTap: () {
                Navigator.of(context).pop();
                _toggleImmersive();
              },
            ),
          ],
        );
      },
    );
  }

  /// 当前阅读位置（0..1），书签与进度共用同一套比例。
  double _currentRatio() {
    final ReaderController? controller = _controller;
    if (controller == null) {
      return 0;
    }
    if (controller.preferences.pageMode == ReaderPageMode.horizontal) {
      if (_slices.length <= 1) {
        return 0;
      }
      return (_pageIndex / (_slices.length - 1)).clamp(0.0, 1.0);
    }
    if (_scroll.hasClients) {
      final ScrollPosition position = _scroll.position;
      if (position.maxScrollExtent > 0) {
        return (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
      }
    }
    return 0;
  }

  Future<void> _addBookmark() async {
    final ReaderController? controller = _controller;
    final BookmarkRepository? repo = _bookmarks;
    if (controller == null || repo == null) {
      return;
    }
    final String? note = await showGlassInputDialog(
      context: context,
      title: '添加书签',
      english: 'ADD BOOKMARK',
      hint: '给这一页写一句备注（可留空）',
      confirmLabel: '保存',
    );
    if (note == null) {
      return;
    }
    await repo.add(
      bookNumber: controller.book.number,
      chapterIndex: controller.currentChapter,
      chapterTitle: controller.chapterTitle,
      ratio: _currentRatio(),
      note: note,
    );
    if (!mounted) {
      return;
    }
    _showHint('书签已保存');
  }

  /// 正文段落。
  ///
  /// 这里刻意使用普通 [Text]：上一版每段都是 [SelectableText]，
  /// 每段都会建一套独立的文本编辑/手势/选择层，一章几十段时滚动直接掉帧，
  /// 长按还会弹出系统放大镜 —— 这两点都不符合需求。
  /// 现在正文只做渲染，长按菜单改由整页手势统一接管。
  Widget _buildParagraph(
    String text,
    ReadingPreferences prefs,
    Color textColor,
  ) {
    return Text(
      text,
      textAlign: TextAlign.justify,
      style: TextStyle(
        fontSize: prefs.fontSize,
        height: prefs.lineHeight,
        letterSpacing: 0.2,
        color: textColor,
        // 显式关闭下划线：正文不需要任何装饰线，
        // 避免主题/继承样式把每行字都画上一条线。
        decoration: TextDecoration.none,
        decorationColor: Colors.transparent,
        decorationStyle: TextDecorationStyle.solid,
        // 正文跟随设置里的字体来源；大标题一律走宋体，不受这里影响。
        fontFamily: _fontFamily,
      ),
    );
  }

  Future<void> _markFinished(ReaderController controller) async {
    final String userName = context.read<UserProfileController>().displayName;
    await controller.markFinished();
    if (!mounted) {
      return;
    }
    await showFinishedShareDialog(
      context,
      book: controller.book,
      userName: userName,
    );
  }

  // ---------------------------------------------------------------- 正文插图

  static final RegExp _imageMarker = RegExp(r'^\[IMG:([^\]]+)\]$');

  bool _isImageMarker(String paragraph) => _imageMarker.hasMatch(paragraph);

  String? _imageKeyOf(String paragraph) =>
      _imageMarker.firstMatch(paragraph)?.group(1);

  /// 章节正文里的插图：从图片存储异步读取，宽度自适应、保持原比例。
  ///
  /// 图片是异步解码的，解码前后高度差几百像素，滚动位置会被整体推走 ——
  /// 那正是「阅读记忆回来以后自己跳一下」的第二个来源。
  /// 这里先解码出真实宽高比再按比例占位，一次布局到位；
  /// 比例按 key 缓存，同一张图第二次进入不会再变。
  Widget _buildInlineImage(ReaderController controller, String key) {
    return FutureBuilder<Uint8List?>(
      future: _imageFuture(controller, key),
      builder: (BuildContext context, AsyncSnapshot<Uint8List?> snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) {
          // 读不到图的段落直接不占位；加载中给一个轻量占位高度。
          return SizedBox(
            height: snapshot.connectionState == ConnectionState.done ? 0 : 72,
          );
        }
        final double? aspect = _imageAspect[key];
        if (aspect == null) {
          _resolveImageAspect(key, bytes);
          return const SizedBox(height: 72);
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Center(
            child: AspectRatio(
              aspectRatio: aspect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  // 按屏幕宽度降采样解码：整页 3000px 的原图直接解会吃掉
                  // 十几 MB 内存，连着几张就能把低端机挤到 OOM 闪退。
                  cacheWidth: _decodeWidthOf(context),
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 插图宽高比缓存（宽 / 高）。
  static final Map<String, double> _imageAspect = <String, double>{};

  /// 插图字节的 Future 缓存：之前每次 build 都新建 Future，
  /// 一 setState 就重新读一遍文件，滚动时疯狂抖动。
  static final Map<String, Future<Uint8List?>> _imageFutures =
      <String, Future<Uint8List?>>{};

  Future<Uint8List?> _imageFuture(ReaderController controller, String key) {
    return _imageFutures.putIfAbsent(key, () {
      if (_imageFutures.length > 160) {
        _imageFutures.remove(_imageFutures.keys.first);
      }
      return controller.imageBytes(key);
    });
  }

  int _decodeWidthOf(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    final double ratio = MediaQuery.devicePixelRatioOf(context);
    return (width * ratio).round().clamp(320, 2400);
  }

  void _resolveImageAspect(String key, Uint8List bytes) {
    if (_imageAspect.containsKey(key)) {
      return;
    }
    // 先占一个 1:1，避免异步期间被反复调用。
    _imageAspect[key] = 1;
    () async {
      try {
        // 只为了拿宽高比：用 320px 的缩略解码即可，
        // 全尺寸解码一张 4000px 的插图要吃掉几十 MB 瞬时内存。
        final ui.Codec codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 320,
        );
        final ui.FrameInfo frame = await codec.getNextFrame();
        final ui.Image image = frame.image;
        final double aspect = image.height <= 0
            ? 1
            : (image.width / image.height).clamp(0.2, 8.0).toDouble();
        image.dispose();
        codec.dispose();
        _imageAspect[key] = aspect;
      } catch (_) {
        // 解不出来就按 1:1 占位，不让一张坏图拖垮整章排版。
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() {});
    }();
  }

  // ---------------------------------------------------------------- 正文构建

  List<String> _paragraphsOf(Chapter chapter) {
    final List<String> lines = chapter.content.split(RegExp(r'\r?\n'));
    final List<String> paragraphs = <String>[];
    final StringBuffer buffer = StringBuffer();
    for (final String line in lines) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        if (buffer.isNotEmpty) {
          paragraphs.add(buffer.toString());
          buffer.clear();
        }
        continue;
      }
      if (buffer.isNotEmpty) {
        buffer.write('\n');
      }
      buffer.write(trimmed);
    }
    if (buffer.isNotEmpty) {
      paragraphs.add(buffer.toString());
    }
    if (paragraphs.isEmpty) {
      final String fallback = chapter.content.trim();
      if (fallback.isNotEmpty) {
        paragraphs.add(fallback);
      }
    }
    return paragraphs;
  }

  /// 带缓存的分段：同一章的正文只切一次。
  ///
  /// `_paragraphsOf` 要对整章跑正则再拼 StringBuffer，一章几千字，
  /// 滚动时一 notify 就重跑一遍，几十章来回切就直接掉帧。
  /// 章节对象是列表里的同一实例，`identical` 就能判断「内容没换」。
  List<String> _paragraphsCached(int index, Chapter chapter) {
    final _ParagraphEntry? cached = _paragraphCache[index];
    if (cached != null && identical(cached.chapter, chapter)) {
      return cached.paragraphs;
    }
    if (_paragraphCache.length >= 64) {
      _paragraphCache.remove(_paragraphCache.keys.first);
    }
    final List<String> paragraphs = _paragraphsOf(chapter);
    _paragraphCache[index] = _ParagraphEntry(chapter, paragraphs);
    return paragraphs;
  }

  void _ensureSlices(ReaderController controller, Size size) {
    final ReadingPreferences prefs = controller.preferences;
    final String signature = <Object>[
      controller.chapterCount,
      controller.chapters.fold<int>(
        0,
        (int sum, Chapter chapter) => sum + chapter.content.length,
      ),
      prefs.fontSize,
      prefs.lineHeight,
      prefs.leftMargin,
      prefs.rightMargin,
      prefs.topMargin,
      prefs.bottomMargin,
      size.width.round(),
      size.height.round(),
    ].join('|');
    if (signature == _sliceSignature) {
      return;
    }
    _sliceSignature = signature;
    _slices = _paginate(controller, size);

    // 按全书字数比例定位：改字号 / 边距后仍停在同一段文字附近。
    int initial = 0;
    final int totalChars = _slices.fold<int>(
      0,
      (int sum, _ReaderSlice slice) => sum + slice.text.length,
    );
    final int target =
        (controller.progress.clamp(0.0, 1.0) * totalChars).round();
    int walked = 0;
    for (int i = 0; i < _slices.length; i++) {
      walked += _slices[i].text.length;
      if (walked >= target) {
        initial = i;
        break;
      }
    }
    _pageIndex = initial;
    _fadeIndex = initial;

    // PageController 只在第一次创建；之后重排只把当前页定位回去。
    // 之前每次重排都新建并 dispose 旧的，切页瞬间会出现空白帧。
    final PageController? existing = _pages;
    if (existing == null) {
      _pages = PageController(initialPage: initial);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !existing.hasClients) {
        return;
      }
      if (existing.page?.round() != initial) {
        existing.jumpToPage(initial);
      }
    });
  }

  List<_ReaderSlice> _paginate(ReaderController controller, Size size) {
    final ReadingPreferences prefs = controller.preferences;
    final double usableWidth = math.max(
      120.0,
      size.width - prefs.leftMargin - prefs.rightMargin,
    );
    final double usableHeight = math.max(
      80.0,
      size.height - prefs.topMargin - prefs.bottomMargin,
    );
    // 先按字数粗算一页容量，再用 TextPainter 真实排版收敛到「一定装得下」，
    // 这样翻页时不会出现被裁掉、下一页又接不上的段落。
    final int roughChars =
        (usableWidth / (prefs.fontSize * 1.02)).floor().clamp(8, 400) *
            (usableHeight / (prefs.fontSize * prefs.lineHeight))
                .floor()
                .clamp(4, 400);
    final TextStyle style = TextStyle(
      fontSize: prefs.fontSize,
      height: prefs.lineHeight,
      letterSpacing: 0.2,
      fontFamily: _fontFamily,
      color: const Color(0xFF000000),
    );

    final List<_ReaderSlice> slices = <_ReaderSlice>[];
    for (int i = 0; i < controller.chapters.length; i++) {
      final String raw = controller.chapters[i].content.trim();
      if (raw.isEmpty) {
        continue;
      }
      // 先按插图标记切成「文字段 / 插图」两部分，插图独占一页。
      final List<_RawPart> parts = <_RawPart>[];
      int cursor = 0;
      for (final RegExpMatch match in _imageMarker.allMatches(raw)) {
        if (match.start > cursor) {
          final String textPart = raw.substring(cursor, match.start).trim();
          if (textPart.isNotEmpty) {
            parts.add(_RawPart.text(textPart));
          }
        }
        parts.add(_RawPart.image(match.group(1)!));
        cursor = match.end;
      }
      if (cursor < raw.length) {
        final String tail = raw.substring(cursor).trim();
        if (tail.isNotEmpty) {
          parts.add(_RawPart.text(tail));
        }
      }
      if (parts.isEmpty) {
        continue;
      }

      bool chapterJustStarted = true;
      for (int partIndex = 0; partIndex < parts.length; partIndex++) {
        final _RawPart part = parts[partIndex];
        final bool isLastPart = partIndex == parts.length - 1;
        final bool isLastChapter = i == controller.chapters.length - 1;

        if (part.imageKey != null) {
          slices.add(
            _ReaderSlice(
              chapterIndex: i,
              text: '[IMG:${part.imageKey}]',
              imageKey: part.imageKey,
              isChapterStart: chapterJustStarted,
              isLastOfBook: isLastPart && isLastChapter,
            ),
          );
          chapterJustStarted = false;
          continue;
        }

        final String text = part.text!;
        int start = 0;
        while (start < text.length) {
          int end = math.min(text.length, start + roughChars);
          // 章首多出「CHAPTER / 标题 / 细线」三行，留给正文的高度更少。
          final double headerReserve =
              chapterJustStarted && start == 0 ? prefs.fontSize * 4.2 : 0;
          final double limit = math.max(40.0, usableHeight - headerReserve);
          end = _fitEnd(text, start, end, style, usableWidth, limit);
          if (end <= start) {
            end = math.min(text.length, start + 1);
          } else if (end < text.length) {
            // 尽量在换行处断页，读起来更整齐（最多回退一行的量）。
            final int newline = text.lastIndexOf('\n', end);
            if (newline > end - 80 && newline > start) {
              end = newline;
            }
          }
          final bool sliceEndsPart = end >= text.length;
          slices.add(
            _ReaderSlice(
              chapterIndex: i,
              text: text.substring(start, end),
              isChapterStart: chapterJustStarted && start == 0,
              isLastOfBook: sliceEndsPart && isLastPart && isLastChapter,
            ),
          );
          chapterJustStarted = false;
          start = end;
        }
      }
    }
    return slices;
  }

  /// 在 [start, roughEnd] 之间二分出「用给定样式一定排得进 limit 高度」的最长前缀。
  int _fitEnd(
    String text,
    int start,
    int roughEnd,
    TextStyle style,
    double width,
    double limit,
  ) {
    bool fits(int end) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: text.substring(start, end), style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.justify,
      )..layout(maxWidth: width);
      final bool ok = painter.height <= limit + 0.5;
      painter.dispose();
      return ok;
    }

    if (fits(roughEnd)) {
      return roughEnd;
    }
    int low = 1;
    int high = roughEnd - start;
    while (low < high) {
      final int mid = (low + high + 1) ~/ 2;
      if (fits(start + mid)) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return start + low;
  }

  Widget _buildScrollBody(ReaderController controller) {
    final ReadingPreferences prefs = controller.preferences;
    final Color textColor =
        ReaderBackgroundView.textColor(controller.backgroundId);
    final Color subColor =
        ReaderBackgroundView.secondaryTextColor(controller.backgroundId);
    // 兜尾：手指离开后系统只会再补一个 ScrollEndNotification，
    // 这里强制刷新一次进度与章节，保证百分比永远停在与画面一致的位置。
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification notification) {
        if (notification is ScrollEndNotification) {
          _syncReadingPosition();
        }
        return false;
      },
      child: ListView.builder(
        key: _listAreaKey,
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(
          prefs.leftMargin,
          prefs.topMargin,
          prefs.rightMargin,
          prefs.bottomMargin + (_immersive ? 56 : 84),
        ),
        itemCount: controller.chapters.length,
        // 每章一个重绘边界：滚动时只重绘进出视口的那一章，
        // 不会把整本书的段落都标脏。
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: false,
        cacheExtent: 600,
        itemBuilder: (BuildContext context, int index) {
          return _chapterChunkCached(controller, index, textColor, subColor);
        },
      ),
    );
  }

  /// 会改变章节外观的所有因素。任一项变了就整片缓存作废。
  String _chunkStamp(
    ReaderController controller,
    Color textColor,
    Color subColor,
    Brightness brightness,
  ) {
    final ReadingPreferences prefs = controller.preferences;
    return <Object>[
      _fontFamily ?? '',
      textColor.value,
      subColor.value,
      prefs.fontSize,
      prefs.lineHeight,
      prefs.paragraphSpacing,
      controller.backgroundId,
      controller.chapters.length,
      controller.isFinished,
      brightness.index,
    ].join('|');
  }

  /// 带缓存的章节整块。
  ///
  /// 控制器每次 notify（换章 / 章节名更新 / 进度的内存更新）都会重建整个
  /// 阅读页面。章节正文本身不会变，所以直接复用上一次的 Widget 实例：
  /// Flutter 遇到同一个实例会跳过 rebuild，也不会重跑布局。
  Widget _chapterChunkCached(
    ReaderController controller,
    int index,
    Color textColor,
    Color subColor,
  ) {
    final String stamp = _chunkStamp(
      controller,
      textColor,
      subColor,
      Theme.of(context).brightness,
    );
    if (stamp != _chunkStampValue) {
      _chunkStampValue = stamp;
      _chunkCache.clear();
      _paragraphCache.clear();
    }
    if (index < 0 || index >= controller.chapters.length) {
      return const SizedBox.shrink();
    }
    final Chapter chapter = controller.chapters[index];
    final _ChunkEntry? cached = _chunkCache[index];
    if (cached != null && identical(cached.chapter, chapter)) {
      return cached.widget;
    }
    final Widget widget = RepaintBoundary(
      child: _buildChapterChunk(controller, index, textColor, subColor),
    );
    if (_chunkCache.length >= 48) {
      _chunkCache.remove(_chunkCache.keys.first);
    }
    _chunkCache[index] = _ChunkEntry(chapter, widget);
    return widget;
  }

  Widget _buildChapterChunk(
    ReaderController controller,
    int index,
    Color textColor,
    Color subColor,
  ) {
    final Chapter chapter = controller.chapters[index];
    final ReadingPreferences prefs = controller.preferences;
    final List<String> paragraphs = _paragraphsCached(index, chapter);
    final bool isLast = index == controller.chapters.length - 1;
    final String heading =
        chapter.title.isEmpty ? '第 ${index + 1} 章' : chapter.title;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(key: _chapterKeys[index], height: 1),
        Text(
          'CHAPTER ${(index + 1).toString().padLeft(2, '0')}',
          style: TextStyle(
            fontSize: 8.6,
            letterSpacing: 2.4,
            color: AppColors.alpha(subColor, 0.72),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          heading,
          style: TextStyle(
            fontFamily: AppFonts.serif,
            fontSize: 17.5,
            height: 1.4,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: textColor,
          ),
        ),
        const SizedBox(height: 10),
        ThinDivider(
          width: 26,
          thickness: 1.1,
          color: AppColors.alpha(textColor, 0.32),
        ),
        const SizedBox(height: 18),
        for (int i = 0; i < paragraphs.length; i++) ...<Widget>[
          if (_isImageMarker(paragraphs[i]))
            _buildInlineImage(controller, _imageKeyOf(paragraphs[i])!)
          else
            _buildParagraph(paragraphs[i], prefs, textColor),
          if (i != paragraphs.length - 1)
            SizedBox(height: prefs.paragraphSpacing),
        ],
        const SizedBox(height: 24),
        SizedBox(key: _chapterEndKeys[index], height: 1),
        if (!isLast) _buildChapterFooter(subColor),
        if (isLast) _buildFinishBlock(controller, textColor, subColor),
        if (isLast) const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildChapterFooter(Color subColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 22),
      child: Center(
        child: Text(
          '· 本章完 ·',
          style: TextStyle(
            fontSize: 10.5,
            letterSpacing: 3.4,
            color: AppColors.alpha(subColor, 0.66),
          ),
        ),
      ),
    );
  }

  Widget _buildFinishBlock(
    ReaderController controller,
    Color textColor,
    Color subColor,
  ) {
    final bool finished = controller.isFinished;
    final String lastChapter = controller.chapterTitle;
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 16),
      child: Column(
        children: <Widget>[
          Text(
            '· 全书完 ·',
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 3.4,
              color: AppColors.alpha(subColor, 0.7),
            ),
          ),
          const SizedBox(height: 16),
          ThinDivider(
            width: 56,
            thickness: 0.9,
            color: AppColors.alpha(textColor, 0.24),
          ),
          const SizedBox(height: 20),
          Text(
            finished ? '这本书已经读完啦' : '故事读到这里就结束了',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.6,
              letterSpacing: 0.5,
              color: textColor,
            ),
          ),
          const SizedBox(height: 16),
          LiquidGlass(
            borderRadius: 16,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
            onTap: finished ? null : () => _markFinished(controller),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  finished
                      ? Icons.check_circle_outline_rounded
                      : Icons.done_all_rounded,
                  size: 17,
                  color: finished
                      ? AppColors.alpha(textColor, 0.7)
                      : Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  finished ? '已标记为已读完' : '标记本书为已读完',
                  style: TextStyle(
                    fontSize: 12.5,
                    letterSpacing: 0.6,
                    color:
                        finished ? AppColors.alpha(textColor, 0.7) : textColor,
                  ),
                ),
              ],
            ),
          ),
          if (finished) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              '读到 $lastChapter',
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: 0.8,
                color: AppColors.alpha(subColor, 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPagedBody(ReaderController controller) {
    final PageController? pages = _pages;
    if (pages == null || _slices.isEmpty) {
      return const SizedBox.shrink();
    }
    final Color textColor =
        ReaderBackgroundView.textColor(controller.backgroundId);
    final Color subColor =
        ReaderBackgroundView.secondaryTextColor(controller.backgroundId);

    // 淡入 / 无动画：单页渲染 + 切换，不再使用 PageView。
    if (controller.preferences.turnAnimation != ReaderTurnAnimation.slide) {
      final int index =
          _slices.isEmpty ? 0 : _fadeIndex.clamp(0, _slices.length - 1);
      final Widget page =
          _buildSlice(controller, _slices[index], textColor, subColor);
      if (controller.preferences.turnAnimation == ReaderTurnAnimation.none) {
        return page;
      }
      return AnimatedSwitcher(
        duration: AppSettingsController.motion(240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: KeyedSubtree(key: ValueKey<int>(index), child: page),
      );
    }

    return PageView.builder(
      controller: pages,
      itemCount: _slices.length,
      onPageChanged: (int index) {
        _pageIndex = index;
        _fadeIndex = index;
        _syncPagedProgress(index);
        if (index == _slices.length - 1) {
          _showHint('本章节已读完了哦！');
        }
      },
      itemBuilder: (BuildContext context, int index) {
        return _buildSlice(controller, _slices[index], textColor, subColor);
      },
    );
  }

  Widget _buildSlice(
    ReaderController controller,
    _ReaderSlice slice,
    Color textColor,
    Color subColor,
  ) {
    final ReadingPreferences prefs = controller.preferences;
    final Chapter chapter = controller.chapters[slice.chapterIndex];
    final String heading =
        chapter.title.isEmpty ? '第 ${slice.chapterIndex + 1} 章' : chapter.title;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        prefs.leftMargin,
        prefs.topMargin,
        prefs.rightMargin,
        prefs.bottomMargin,
      ),
      // 分页模式不再套滚动视图：切页只按左右翻，页面内不允许上下滑动。
      // ClipRect 兜住估算容量与实际行高之间的误差，
      // 避免调大上下边距后最后一行被切一半、看着像「字消失了」。
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (slice.imageKey != null)
              // 插图页：独占整页，顶部仍保留章节归属，内容交给自适应图片。
              _buildInlineImage(controller, slice.imageKey!)
            else ...<Widget>[
              if (slice.isChapterStart) ...<Widget>[
                Text(
                  'CHAPTER ${(slice.chapterIndex + 1).toString().padLeft(2, '0')}',
                  style: TextStyle(
                    fontSize: 8.6,
                    letterSpacing: 2.4,
                    color: AppColors.alpha(subColor, 0.72),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  heading,
                  style: TextStyle(
                    fontFamily: AppFonts.serif,
                    fontSize: 16.5,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 10),
                ThinDivider(
                  width: 26,
                  thickness: 1.1,
                  color: AppColors.alpha(textColor, 0.32),
                ),
                const SizedBox(height: 16),
              ],
              _buildParagraph(slice.text, prefs, textColor),
            ],
            if (slice.isLastOfBook)
              _buildFinishBlock(controller, textColor, subColor),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 页面骨架

  @override
  Widget build(BuildContext context) {
    _fontFamily = context.watch<AppSettingsController>().fontFamilyOverride;
    final ReaderController? controller = _controller;
    if (controller == null || !_loaded) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: CircularProgressIndicator(strokeWidth: 1.6)),
      );
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, Widget? child) {
        if (!controller.hasChapters) {
          return _buildEmpty(controller);
        }
        _ensureChapterKeys(controller.chapterCount);
        return ReaderBackgroundView(
          backgroundId: controller.backgroundId,
          customPath: _customBackgroundPath(controller),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final Size size =
                    Size(constraints.maxWidth, constraints.maxHeight);
                final bool paged = controller.preferences.pageMode ==
                    ReaderPageMode.horizontal;
                if (paged) {
                  _ensureSlices(controller, size);
                }
                return Stack(
                  children: <Widget>[
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: _handleTapUp,
                        onDoubleTap: _toggleImmersive,
                        onLongPress: _handleLongPress,
                        child: _buildReadingSurface(controller, size),
                      ),
                    ),
                    // 续读定位完成前用底色盖住正文：粗跳 → 精确落位要等
                    // 几帧，露出来就是「抽搐好几下」。挡板最多存在 1.5 秒。
                    // 撤板不是硬切：150ms 淡出，视觉上像正文「浮」出来。
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: _positioned,
                        child: AnimatedOpacity(
                          opacity: _positioned ? 0 : 1,
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOut,
                          child: ColoredBox(
                            color: _customBackgroundPath(controller) == null
                                ? ReaderBackgroundView.baseColor(
                                    controller.backgroundId,
                                  )
                                : const Color(0xF0101010),
                          ),
                        ),
                      ),
                    ),
                    // 背景压暗：阅读设置里的「背景微调」。
                    if (controller.preferences.backgroundDim > 0)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: AppColors.alpha(
                              Colors.black,
                              controller.preferences.backgroundDim / 100,
                            ),
                          ),
                        ),
                      ),
                    // 阅读水印已整体移除：阅读页只保留正文文字。
                    if (!_immersive)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: _buildHeader(controller),
                      ),
                    if (!_immersive)
                      Positioned(
                        right: 8,
                        top: 0,
                        bottom: 0,
                        child: Center(child: _buildSidebar(controller)),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: _immersive ? 96 : 88,
                      child: Center(child: _buildHint()),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildReadingSurface(ReaderController controller, Size size) {
    final bool paged =
        controller.preferences.pageMode == ReaderPageMode.horizontal;
    final Widget raw =
        paged ? _buildPagedBody(controller) : _buildScrollBody(controller);
    // 兜底：正文区域内的所有文字都不带下划线，
    // 避免任何上层样式把「每行字下面一条线」带进来。
    final Widget content = DefaultTextStyle.merge(
      style: const TextStyle(
        decoration: TextDecoration.none,
        decorationColor: Colors.transparent,
      ),
      child: raw,
    );
    if (_immersive) {
      return content;
    }
    final bool dark =
        ReaderBackgroundView.isDarkBackground(controller.backgroundId);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 52, 8, 8),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.alpha(dark ? Colors.black : Colors.white, 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.alpha(dark ? Colors.white : Colors.black, 0.13),
            width: 0.8,
          ),
        ),
        child: Stack(
          children: <Widget>[
            content,
            // 进度细线：贴在正文卡片下沿的一根 2px 光带。
            // 不占正文空间，也不像浮窗一样挡字，余光扫一眼就知道读到哪了。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: IgnorePointer(
                child: ValueListenableBuilder<double>(
                  valueListenable: _progressLine,
                  builder: (BuildContext context, double value, Widget? child) {
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: value.clamp(0.0, 1.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: <Color>[
                                AppColors.alpha(
                                  AppColors.accent(
                                    Theme.of(context).brightness,
                                  ),
                                  0.35,
                                ),
                                AppColors.alpha(
                                  AppColors.accent(
                                    Theme.of(context).brightness,
                                  ),
                                  0.85,
                                ),
                              ],
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: AppColors.alpha(
                                  AppColors.accent(
                                    Theme.of(context).brightness,
                                  ),
                                  0.45,
                                ),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ReaderController controller) {
    final Color textColor =
        ReaderBackgroundView.textColor(controller.backgroundId);
    final Color subColor =
        ReaderBackgroundView.secondaryTextColor(controller.backgroundId);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              PressableScale(
                onTap: () => Navigator.of(context).maybePop(),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(Icons.arrow_back_rounded,
                      size: 18, color: textColor),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      controller.book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      controller.chapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        letterSpacing: 0.6,
                        color: AppColors.alpha(subColor, 0.9),
                      ),
                    ),
                  ],
                ),
              ),
              PressableScale(
                onTap: _toggleImmersive,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.fullscreen_rounded,
                    size: 18,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ThinDivider(
            thickness: 0.7,
            color: AppColors.alpha(textColor, 0.16),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(ReaderController controller) {
    return ReaderSidebar(
      bookLabel: '${controller.book.title} - ${controller.book.author}',
      textColor: ReaderBackgroundView.textColor(controller.backgroundId),
      onSettings: _openSettings,
      onCatalog: _openCatalog,
    );
  }

  Widget _buildHint() {
    final ReaderController? controller = _controller;
    final bool visible = _hint != null;
    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      child: visible
          ? LiquidGlass(
              borderRadius: 13,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shadows: false,
              child: Text(
                _hint!,
                style: TextStyle(
                  fontSize: 11.5,
                  letterSpacing: 0.6,
                  color: controller == null
                      ? null
                      : ReaderBackgroundView.textColor(controller.backgroundId),
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildEmpty(ReaderController controller) {
    return GridBackground(
      child: SafeArea(
        child: Column(
          children: <Widget>[
            PageTopBar(title: controller.book.title, english: 'Reader'),
            const Expanded(
              child: Center(
                child: PlaceholderPanel(
                  title: '还没有正文',
                  english: 'No chapters',
                  description: '这本书的章节内容是空的，回到详情页重新导入或检查源文件。',
                  icon: Icons.menu_book_outlined,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _customBackgroundPath(ReaderController controller) {
    final String id = controller.backgroundId;
    for (final ReadingBackground background in controller.customBackgrounds) {
      if (background.id == id) {
        return background.path;
      }
    }
    return null;
  }
}

/// 章节分段缓存条目（章节对象用来判断内容是否被替换）。
class _ParagraphEntry {
  const _ParagraphEntry(this.chapter, this.paragraphs);

  final Chapter chapter;
  final List<String> paragraphs;
}

/// 章节整块 Widget 缓存条目。
class _ChunkEntry {
  const _ChunkEntry(this.chapter, this.widget);

  final Chapter chapter;
  final Widget widget;
}

/// 左右分页模式中的一页。
class _ReaderSlice {
  const _ReaderSlice({
    required this.chapterIndex,
    required this.text,
    required this.isChapterStart,
    required this.isLastOfBook,
    this.imageKey,
  });

  final int chapterIndex;
  final String text;
  final bool isChapterStart;
  final bool isLastOfBook;

  /// 非空时这一页是插图页：text 只是标记，渲染时用这张图替代正文。
  final String? imageKey;
}

/// 分页时把章节内容切成的最小单元：一段纯文字，或一张插图。
class _RawPart {
  const _RawPart.text(this.text) : imageKey = null;
  const _RawPart.image(this.imageKey) : text = null;

  final String? text;
  final String? imageKey;
}

/// 目录弹窗中的一行。
class _CatalogRow extends StatelessWidget {
  const _CatalogRow({
    required this.index,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color color = selected
        ? AppColors.accent(brightness)
        : AppColors.textPrimary(brightness);
    return PressableScale(
      onTap: onTap,
      pressedScale: 0.99,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppColors.alpha(AppColors.divider(brightness), 0.28),
              width: 0.7,
            ),
          ),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 30,
              child: Text(
                (index + 1).toString().padLeft(2, '0'),
                style: TextStyle(
                  fontFamily: AppFonts.serif,
                  fontSize: 10,
                  letterSpacing: 0.6,
                  color: AppColors.textTertiary(brightness),
                ),
              ),
            ),
            Expanded(
              child: Text(
                title.isEmpty ? '第 ${index + 1} 章' : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  letterSpacing: 0.3,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: color,
                ),
              ),
            ),
            if (selected)
              Icon(
                Icons.play_arrow_rounded,
                size: 15,
                color: AppColors.accent(brightness),
              ),
          ],
        ),
      ),
    );
  }
}
