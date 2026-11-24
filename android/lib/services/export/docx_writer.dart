import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 要嵌进 docx 的一张图。
class DocxImage {
  const DocxImage({
    required this.bytes,
    required this.extension,
    required this.widthPx,
    required this.heightPx,
  });

  final Uint8List bytes;

  /// `png` 或 `jpeg`。
  final String extension;
  final int widthPx;
  final int heightPx;
}

/// 极简 docx 生成器：手写 OOXML + zip，只覆盖本项目日记导出需要的排版。
///
/// 支持的块：大标题、灰色副标题、小节标题、正文段落、居中插图、分隔线。
/// 不定义复杂样式表，字体与字号直接写在 run 属性上，避免 Word / WPS
/// 对样式继承的处理差异。
class DocxWriter {
  DocxWriter();

  final List<String> _blocks = <String>[];
  final List<DocxImage> _images = <DocxImage>[];
  int _paragraphId = 0;

  static const String _fontAscii = 'Segoe UI';
  static const String _fontEastAsia = '微软雅黑';

  /// 正文默认字号，单位半磅（21 = 10.5pt，相当于五号）。
  static const int _bodySize = 21;

  void title(String text) {
    _blocks.add(_paragraph(
      _run(text, size: 44, bold: true),
      align: 'center',
      spacingBefore: 0,
      spacingAfter: 200,
    ));
  }

  void subtitle(String text) {
    _blocks.add(_paragraph(
      _run(text, size: 18, color: 'FF8A8A8A'),
      align: 'center',
      spacingAfter: 360,
    ));
  }

  void heading(String text) {
    _blocks.add(_paragraph(
      _run(text, size: 32, bold: true),
      spacingBefore: 320,
      spacingAfter: 140,
      keepNext: true,
    ));
  }

  /// 一行元信息（日期 / 关联番剧），灰色小字。
  void meta(String text) {
    _blocks.add(_paragraph(
      _run(text, size: 19, color: 'FF6B6B6B'),
      spacingAfter: 80,
      keepNext: true,
    ));
  }

  void paragraph(String text) {
    _blocks.add(_paragraph(
      _run(text, size: _bodySize),
      spacingAfter: 80,
      lineSpacing: 300,
    ));
  }

  void separator(String text) {
    _blocks.add(_paragraph(
      _run(text, size: _bodySize, color: 'FFBFBFBF'),
      align: 'center',
      spacingBefore: 200,
      spacingAfter: 200,
    ));
  }

  /// 插图：居中，宽度按 [widthCm] 换算，高度按原图比例。
  void image(DocxImage image, {double widthCm = 8}) {
    final index = _images.length;
    _images.add(image);
    final maxWidthEmu = (widthCm / 2.54 * 914400).round();
    final maxHeightEmu = (12 / 2.54 * 914400).round();
    var cx = maxWidthEmu;
    var cy = image.widthPx == 0
        ? maxHeightEmu
        : (maxWidthEmu * image.heightPx / image.widthPx).round();
    if (cy > maxHeightEmu) {
      cx = image.widthPx == 0
          ? maxWidthEmu
          : (maxHeightEmu * image.widthPx / image.heightPx).round();
      cy = maxHeightEmu;
    }
    final id = ++_paragraphId;
    final name = 'image${index + 1}.${image.extension}';
    _blocks.add(
      '<w:p><w:pPr><w:jc w:val="center"/>'
      '<w:spacing w:before="120" w:after="120"/></w:pPr>'
      '<w:r><w:drawing>'
      '<wp:inline distT="0" distB="0" distL="0" distR="0">'
      '<wp:extent cx="$cx" cy="$cy"/>'
      '<wp:docPr id="$id" name="图片 $id"/>'
      '<wp:cNvGraphicFramePr>'
      '<a:graphicFrameLocks noChangeAspect="1"/>'
      '</wp:cNvGraphicFramePr>'
      '<a:graphic>'
      '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/'
      'picture">'
      '<pic:pic>'
      '<pic:nvPicPr>'
      '<pic:cNvPr id="$id" name="$name"/>'
      '<pic:cNvPicPr/>'
      '</pic:nvPicPr>'
      '<pic:blipFill>'
      '<a:blip r:embed="rId${index + 2}"/>'
      '<a:stretch><a:fillRect/></a:stretch>'
      '</pic:blipFill>'
      '<pic:spPr>'
      '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
      '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
      '</pic:spPr>'
      '</pic:pic>'
      '</a:graphicData>'
      '</a:graphic>'
      '</wp:inline>'
      '</w:drawing></w:r></w:p>',
    );
  }

  Uint8List build() {
    final archive = Archive();

    void addText(String name, String content) {
      archive.addFile(
        ArchiveFile.bytes(name, Uint8List.fromList(utf8.encode(content))),
      );
    }

    addText('[Content_Types].xml', _contentTypes());
    addText('_rels/.rels', _rootRels());
    addText('word/document.xml', _document());
    addText('word/styles.xml', _styles());
    addText('word/_rels/document.xml.rels', _documentRels());
    for (var i = 0; i < _images.length; i++) {
      final image = _images[i];
      archive.addFile(
        ArchiveFile.bytes('word/media/image${i + 1}.${image.extension}',
            image.bytes),
      );
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  String _contentTypes() {
    final hasPng = _images.any((image) => image.extension == 'png');
    final hasJpeg = _images.any((image) => image.extension == 'jpeg');
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
          'content-types">')
      ..write('<Default Extension="rels" ContentType="application/'
          'vnd.openxmlformats-package.relationships+xml"/>')
      ..write('<Default Extension="xml" ContentType="application/xml"/>');
    if (hasPng) {
      buffer.write('<Default Extension="png" ContentType="image/png"/>');
    }
    if (hasJpeg) {
      buffer.write('<Default Extension="jpeg" ContentType="image/jpeg"/>');
    }
    buffer
      ..write('<Override PartName="/word/document.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>')
      ..write('<Override PartName="/word/styles.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>')
      ..write('</Types>');
    return buffer.toString();
  }

  String _rootRels() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
        'relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/officeDocument" '
        'Target="word/document.xml"/>'
        '</Relationships>';
  }

  String _documentRels() {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Relationships xmlns="http://schemas.openxmlformats.org/package/'
          '2006/relationships">')
      ..write('<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
          'officeDocument/2006/relationships/styles" Target="styles.xml"/>');
    for (var i = 0; i < _images.length; i++) {
      final image = _images[i];
      buffer.write('<Relationship Id="rId${i + 2}" Type="http://'
          'schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/image${i + 1}.${image.extension}"/>');
    }
    buffer.write('</Relationships>');
    return buffer.toString();
  }

  String _document() {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<w:document '
          'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
          'relationships" '
          'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/'
          'wordprocessingDrawing" '
          'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">')
      ..write('<w:body>');
    for (final block in _blocks) {
      buffer.write(block);
    }
    // 结尾空段落，避免最后一篇贴着页面底边。
    buffer.write('<w:p/>');
    buffer.write('<w:sectPr>'
        '<w:pgSz w:w="11906" w:h="16838"/>'
        '<w:pgMar w:top="1440" w:right="1418" w:bottom="1440" w:left="1418" '
        'w:header="851" w:footer="992" w:gutter="0"/>'
        '<w:cols w:space="425"/>'
        '<w:docGrid w:linePitch="312"/>'
        '</w:sectPr>');
    buffer.write('</w:body></w:document>');
    return buffer.toString();
  }

  String _styles() {
    final font = '<w:rFonts w:ascii="$_fontAscii" w:hAnsi="$_fontAscii" '
        'w:eastAsia="$_fontEastAsia"/>';
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/'
        '2006/main">'
        '<w:docDefaults><w:rPrDefault><w:rPr>$font'
        '<w:sz w:val="$_bodySize"/><w:szCs w:val="$_bodySize"/>'
        '<w:lang w:val="en-US" w:eastAsia="zh-CN"/>'
        '</w:rPr></w:rPrDefault>'
        '<w:pPrDefault><w:pPr><w:spacing w:after="80" w:line="300" '
        'w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
        '<w:name w:val="Normal"/><w:qFormat/>'
        '<w:pPr><w:spacing w:after="80" w:line="300" w:lineRule="auto"/></w:pPr>'
        '</w:style>'
        '</w:styles>';
  }

  String _paragraph(
    String runs, {
    String? align,
    int? spacingBefore,
    int? spacingAfter,
    int? lineSpacing,
    bool keepNext = false,
  }) {
    final props = StringBuffer('<w:pPr>');
    if (keepNext) props.write('<w:keepNext/>');
    final spacing = StringBuffer('<w:spacing');
    if (spacingBefore != null) spacing.write(' w:before="$spacingBefore"');
    if (spacingAfter != null) spacing.write(' w:after="$spacingAfter"');
    if (lineSpacing != null) spacing.write(' w:line="$lineSpacing"');
    spacing.write(' w:lineRule="auto"/>');
    props.write(spacing);
    if (align != null) props.write('<w:jc w:val="$align"/>');
    props.write('</w:pPr>');
    return '<w:p>$props$runs</w:p>';
  }

  String _run(
    String text, {
    int? size,
    bool bold = false,
    String? color,
  }) {
    final props = StringBuffer('<w:rPr>');
    props.write('<w:rFonts w:ascii="$_fontAscii" w:hAnsi="$_fontAscii" '
        'w:eastAsia="$_fontEastAsia"/>');
    if (bold) props.write('<w:b/><w:bCs/>');
    if (color != null) props.write('<w:color w:val="$color"/>');
    if (size != null) props.write('<w:sz w:val="$size"/><w:szCs w:val="$size"/>');
    props.write('</w:rPr>');
    return '<w:r>$props<w:t xml:space="preserve">${_escape(text)}</w:t></w:r>';
  }

  static String _escape(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      switch (rune) {
        case 0x09:
        case 0x0A:
          buffer.writeCharCode(rune);
        case 0x26:
          buffer.write('&amp;');
        case 0x3C:
          buffer.write('&lt;');
        case 0x3E:
          buffer.write('&gt;');
        case 0x22:
          buffer.write('&quot;');
        default:
          if (rune < 0x20) continue;
          buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }
}
