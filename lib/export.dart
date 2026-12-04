import 'dart:io';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';

/// يحفظ جدولًا في ملف xlsx يختاره المستخدم. يُرجع المسار أو null عند الإلغاء.
Future<String?> exportXlsx({
  required String suggestedName,
  required List<String> headers,
  required List<List<Object?>> rows,
}) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'حفظ ملف Excel',
    fileName: suggestedName,
    type: FileType.custom,
    allowedExtensions: ['xlsx'],
  );
  if (path == null) return null;
  final out = path.toLowerCase().endsWith('.xlsx') ? path : '$path.xlsx';

  final book = Excel.createExcel();
  final sheet = book[book.getDefaultSheet()!];
  sheet.appendRow(headers.map((h) => TextCellValue(h)).toList());
  for (final r in rows) {
    sheet.appendRow(r.map<CellValue>((v) {
      if (v is int) return IntCellValue(v);
      if (v is double) {
        return v == v.truncateToDouble()
            ? IntCellValue(v.toInt())
            : DoubleCellValue(v);
      }
      return TextCellValue(v?.toString() ?? '');
    }).toList());
  }
  final bytes = book.encode();
  if (bytes == null) throw 'فشل إنشاء الملف.';
  await File(out).writeAsBytes(bytes);
  return out;
}
