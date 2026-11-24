import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 一张工作表。
///
/// 单元格按类型自动判定：`String` 写文本、`num` 写数字、其余（含 null）留空。
/// [decimalColumns] 里的列用 `0.0` 格式，其余数字列用常规格式。
class XlsxSheet {
  XlsxSheet({
    required this.name,
    required this.headers,
    required this.rows,
    this.columnWidths = const [],
    this.decimalColumns = const {},
  });

  final String name;
  final List<String> headers;
  final List<List<Object?>> rows;

  /// 每列宽度（字符数），缺的列不设宽度。
  final List<double> columnWidths;

  /// 需要 `0.0` 显示格式的列下标（从 0 开始）。
  final Set<int> decimalColumns;
}

/// 极简 xlsx 生成器：手写 OOXML + zip 打包，不引第三方表格库。
///
/// 只覆盖本项目导出需要的特性：多张表、表头样式（加粗 / 灰底 / 边框）、
/// 冻结首行、列宽、自动筛选、数字格式。文本一律用 inlineStr，
/// 不建 sharedStrings，省一张表也省去索引维护。
class XlsxWriter {
  XlsxWriter(this.sheets);

  final List<XlsxSheet> sheets;

  Uint8List build() {
    if (sheets.isEmpty) {
      throw ArgumentError('xlsx 至少需要一张工作表');
    }
    final archive = Archive();

    void addText(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile.bytes(name, Uint8List.fromList(bytes)));
    }

    addText('[Content_Types].xml', _contentTypes());
    addText('_rels/.rels', _rootRels());
    addText('xl/workbook.xml', _workbook());
    addText('xl/_rels/workbook.xml.rels', _workbookRels());
    addText('xl/styles.xml', _styles());
    for (var i = 0; i < sheets.length; i++) {
      addText('xl/worksheets/sheet${i + 1}.xml', _sheet(sheets[i]));
    }

    final bytes = ZipEncoder().encode(archive);
    return Uint8List.fromList(bytes);
  }

  String _contentTypes() {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
          'content-types">')
      ..write('<Default Extension="rels" ContentType="application/'
          'vnd.openxmlformats-package.relationships+xml"/>')
      ..write('<Default Extension="xml" ContentType="application/xml"/>')
      ..write('<Override PartName="/xl/workbook.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>')
      ..write('<Override PartName="/xl/styles.xml" ContentType="application/'
          'vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>');
    for (var i = 0; i < sheets.length; i++) {
      buffer.write('<Override PartName="/xl/worksheets/sheet${i + 1}.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.'
          'spreadsheetml.worksheet+xml"/>');
    }
    buffer.write('</Types>');
    return buffer.toString();
  }

  String _rootRels() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
        'relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/officeDocument" '
        'Target="xl/workbook.xml"/>'
        '</Relationships>';
  }

  String _workbook() {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/'
          '2006/main" xmlns:r="http://schemas.openxmlformats.org/'
          'officeDocument/2006/relationships">')
      ..write('<workbookPr/>')
      ..write('<bookViews><workbookView/></bookViews>')
      ..write('<sheets>');
    for (var i = 0; i < sheets.length; i++) {
      buffer.write('<sheet name="${_escape(sheets[i].name)}" '
          'sheetId="${i + 1}" r:id="rId${i + 1}"/>');
    }
    buffer.write('</sheets></workbook>');
    return buffer.toString();
  }

  String _workbookRels() {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Relationships xmlns="http://schemas.openxmlformats.org/package/'
          '2006/relationships">');
    for (var i = 0; i < sheets.length; i++) {
      buffer.write('<Relationship Id="rId${i + 1}" Type="http://'
          'schemas.openxmlformats.org/officeDocument/2006/relationships/'
          'worksheet" Target="worksheets/sheet${i + 1}.xml"/>');
    }
    buffer.write('<Relationship Id="rId${sheets.length + 1}" Type="http://'
        'schemas.openxmlformats.org/officeDocument/2006/relationships/styles" '
        'Target="styles.xml"/>');
    buffer.write('</Relationships>');
    return buffer.toString();
  }

  /// 样式索引：0 默认 / 1 表头 / 2 文本 / 3 数字 / 4 一位小数。
  String _styles() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/'
        '2006/main">'
        '<numFmts count="1"><numFmt numFmtId="164" formatCode="0.0"/></numFmts>'
        '<fonts count="2">'
        '<font><sz val="11"/><color rgb="FF1F1F1F"/><name val="等线"/>'
        '<family val="2"/><charset val="134"/></font>'
        '<font><b/><sz val="11"/><color rgb="FF1F1F1F"/><name val="等线"/>'
        '<family val="2"/><charset val="134"/></font>'
        '</fonts>'
        '<fills count="3">'
        '<fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFEDEDED"/>'
        '<bgColor indexed="64"/></patternFill></fill>'
        '</fills>'
        '<borders count="2">'
        '<border><left/><right/><top/><bottom/><diagonal/></border>'
        '<border><left style="thin"><color rgb="FFBFBFBF"/></left>'
        '<right style="thin"><color rgb="FFBFBFBF"/></right>'
        '<top style="thin"><color rgb="FFBFBFBF"/></top>'
        '<bottom style="thin"><color rgb="FFBFBFBF"/></bottom>'
        '<diagonal/></border>'
        '</borders>'
        '<cellStyleXfs count="1">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>'
        '</cellStyleXfs>'
        '<cellXfs count="5">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" '
        'applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="center" vertical="center"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" '
        'applyBorder="1" applyAlignment="1">'
        '<alignment vertical="center"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" '
        'applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" '
        'applyNumberFormat="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        '</cellXfs>'
        '<cellStyles count="1">'
        '<cellStyle name="常规" xfId="0" builtinId="0"/>'
        '</cellStyles>'
        '</styleSheet>';
  }

  String _sheet(XlsxSheet sheet) {
    final rowCount = sheet.rows.length + 1;
    final colCount = sheet.headers.length;
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/'
          'spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/'
          'officeDocument/2006/relationships">')
      ..write('<dimension ref="A1:${_columnName(colCount)}$rowCount"/>')
      ..write('<sheetViews><sheetView workbookViewId="0">'
          '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" '
          'state="frozen"/>'
          '<selection pane="bottomLeft" activeCell="A2" sqref="A2"/>'
          '</sheetView></sheetViews>')
      ..write('<sheetFormatPr defaultRowHeight="18"/>');

    if (sheet.columnWidths.isNotEmpty) {
      buffer.write('<cols>');
      for (var i = 0; i < sheet.columnWidths.length; i++) {
        buffer.write('<col min="${i + 1}" max="${i + 1}" '
            'width="${sheet.columnWidths[i]}" customWidth="1"/>');
      }
      buffer.write('</cols>');
    }

    buffer.write('<sheetData>');
    buffer.write('<row r="1" ht="24" customHeight="1">');
    for (var i = 0; i < sheet.headers.length; i++) {
      buffer.write(_textCell('${_columnName(i + 1)}1', sheet.headers[i], 1));
    }
    buffer.write('</row>');

    for (var r = 0; r < sheet.rows.length; r++) {
      final rowIndex = r + 2;
      buffer.write('<row r="$rowIndex">');
      final row = sheet.rows[r];
      for (var c = 0; c < colCount; c++) {
        final value = c < row.length ? row[c] : null;
        final ref = '${_columnName(c + 1)}$rowIndex';
        if (value is num) {
          final style = sheet.decimalColumns.contains(c) ? 4 : 3;
          buffer.write('<c r="$ref" s="$style"><v>'
              '${_numberText(value)}</v></c>');
        } else if (value != null) {
          final text = value.toString();
          if (text.isEmpty) {
            buffer.write('<c r="$ref" s="2"/>');
          } else {
            buffer.write(_textCell(ref, text, 2));
          }
        } else {
          buffer.write('<c r="$ref" s="2"/>');
        }
      }
      buffer.write('</row>');
    }
    buffer.write('</sheetData>');

    if (rowCount > 1) {
      buffer.write('<autoFilter ref="A1:${_columnName(colCount)}$rowCount"/>');
    }
    buffer.write('</worksheet>');
    return buffer.toString();
  }

  String _textCell(String ref, String text, int style) {
    return '<c r="$ref" s="$style" t="inlineStr"><is>'
        '<t xml:space="preserve">${_escape(text)}</t></is></c>';
  }

  static String _numberText(num value) {
    if (value is int) return '$value';
    if (value == value.truncateToDouble() && value.abs() < 1e15) {
      return value.toStringAsFixed(1);
    }
    return '$value';
  }

  /// 0 → A、25 → Z、26 → AA。
  static String _columnName(int index) {
    var name = '';
    var current = index;
    while (current > 0) {
      final remainder = (current - 1) % 26;
      name = String.fromCharCode(65 + remainder) + name;
      current = (current - 1) ~/ 26;
    }
    return name;
  }

  /// XML 转义，并剔掉 XML 1.0 不允许的控制字符。
  static String _escape(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      switch (rune) {
        case 0x09:
        case 0x0A:
        case 0x0D:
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
