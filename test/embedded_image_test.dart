import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakanowenku/core/services/book_parser.dart';

/// 1x1 透明 PNG。
final Uint8List _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Uint8List _buildEpub() {
  final Archive archive = Archive();
  void add(String name, List<int> bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('mimetype', utf8.encode('application/epub+zip'));
  add(
    'META-INF/container.xml',
    utf8.encode(
      '<?xml version="1.0"?>'
      '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="OEBPS/content.opf" '
      'media-type="application/oebps-package+xml"/></rootfiles></container>',
    ),
  );
  add(
    'OEBPS/content.opf',
    utf8.encode(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:title>测试书</dc:title><dc:creator>测试作者</dc:creator>'
      '</metadata><manifest>'
      '<item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>'
      '<item id="pic" href="Images/pic.png" media-type="image/png"/>'
      '</manifest><spine><itemref idref="ch1"/></spine></package>',
    ),
  );
  add(
    'OEBPS/Text/ch1.xhtml',
    utf8.encode(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>'
      '<body><h1>第一章</h1><p>正文第一段。</p>'
      '<p><img src="../Images/pic.png" alt="插图"/></p>'
      '<p>正文第二段。</p></body></html>',
    ),
  );
  add('OEBPS/Images/pic.png', _pixel);

  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  test('EPUB 内嵌插图会被抽成 [IMG:N] 标记并收集字节', () async {
    final List<ParsedBook> books =
        await const BookParser().parseBytes('测试.epub', _buildEpub());

    expect(books, hasLength(1));
    final ParsedBook book = books.single;
    expect(book.title, '测试书');
    expect(book.author, '测试作者');
    expect(book.images, hasLength(1));
    expect(book.imageExtensions.single, '.png');

    final String text = book.chapters.map((c) => c.content).join('\n');
    expect(text, contains('[IMG:0]'));
    expect(text, isNot(contains('<img')));
  });
}
