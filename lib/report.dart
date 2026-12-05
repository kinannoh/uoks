import 'dart:io';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'logic.dart';

/// يحمّل خطًا عربيًا من خطوط Windows المثبّتة على الجهاز.
pw.Font? _systemFont(List<String> names) {
  final win = Platform.environment['WINDIR'] ?? r'C:\Windows';
  for (final n in names) {
    final f = File('$win\\Fonts\\$n');
    if (f.existsSync()) {
      return pw.Font.ttf(f.readAsBytesSync().buffer.asByteData());
    }
  }
  return null;
}

String _date() {
  final d = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// عمود في جدول التقرير. الأعمدة تُعطى بترتيب القراءة: الأول أقصى اليمين.
class PdfCol {
  final String title;
  final pw.TableColumnWidth width;
  final bool center;
  PdfCol(this.title, this.width, {this.center = false});
}

/// الباني العام: ترويسة (شعار + عنوان + أسطر معلومات) ثم جدول عربي من اليمين لليسار.
Future<void> _writeTablePdf(
  String path, {
  required String title,
  required List<String> info,
  required List<PdfCol> cols,
  required List<List<String>> rows,
  String emptyText = 'لا توجد بيانات.',
}) async {
  final regular = _systemFont(['tahoma.ttf', 'arial.ttf', 'segoeui.ttf']);
  if (regular == null) {
    throw 'لم يُعثر على خط عربي في Windows (tahoma أو arial).';
  }
  final bold =
      _systemFont(['tahomabd.ttf', 'arialbd.ttf', 'segoeuib.ttf']) ?? regular;

  pw.Widget text(String t,
          {double size = 9, bool isBold = false, pw.TextAlign? align}) =>
      pw.Text(
        t,
        textDirection: pw.TextDirection.rtl,
        textAlign: align ?? pw.TextAlign.right,
        style: pw.TextStyle(font: isBold ? bold : regular, fontSize: size),
      );

  pw.Widget cell(String t, bool center, {bool head = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: text(t,
            size: head ? 9.5 : 8.5,
            isBold: head,
            align: center ? pw.TextAlign.center : null),
      );

  // pw.Table يرتّب الأعمدة من اليسار؛ نقلب الترتيب ليظهر العمود الأول أقصى اليمين.
  final rev = cols.reversed.toList();
  final widths = <int, pw.TableColumnWidth>{
    for (var i = 0; i < rev.length; i++) i: rev[i].width,
  };
  final header = pw.TableRow(
    repeat: true,
    decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFDCE5EA)),
    children: [for (final c in rev) cell(c.title, c.center, head: true)],
  );
  final body = [
    for (final r in rows)
      pw.TableRow(children: [
        for (var i = 0; i < rev.length; i++)
          cell(r[cols.length - 1 - i], rev[i].center),
      ]),
  ];

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(28),
      header: (ctx) => ctx.pageNumber == 1
          ? pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 10),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  text(title, size: 18, isBold: true),
                  pw.SizedBox(height: 4),
                  for (final l in info) text(l, size: 10),
                ],
              ),
            )
          : pw.SizedBox(height: 0),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.center,
        child: pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}',
            style: pw.TextStyle(font: regular, fontSize: 8)),
      ),
      build: (ctx) => [
        if (rows.isEmpty)
          text(emptyText, size: 11)
        else
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
            columnWidths: widths,
            children: [header, ...body],
          ),
      ],
    ),
  );
  await File(path).writeAsBytes(await doc.save());
}

/// تقرير الخريجين المحتملين.
Future<void> writeGraduatesPdf(
  String path, {
  required List<Map<String, Object?>> rows,
  required int minHours,
  required String major,
}) =>
    _writeTablePdf(
      path,
      title: 'تقرير الخريجين المحتملين',
      info: [
        'الاختصاص المعتمد: $major',
        'الحد الأدنى للساعات: $minHours',
        'عدد الطلاب: ${rows.length}',
        'تاريخ التقرير: ${_date()}',
      ],
      cols: [
        PdfCol('#', pw.FixedColumnWidth(26), center: true),
        PdfCol('الرقم الجامعي', pw.FixedColumnWidth(72)),
        PdfCol('الاسم', pw.FlexColumnWidth(3)),
        PdfCol('الساعات', pw.FixedColumnWidth(48), center: true),
        PdfCol('المتبقي', pw.FixedColumnWidth(48), center: true),
        PdfCol('المقررات المتبقية', pw.FlexColumnWidth(5)),
      ],
      rows: [
        for (var i = 0; i < rows.length; i++)
          [
            '${i + 1}',
            '${rows[i]['student_id'] ?? ''}',
            '${rows[i]['student_name'] ?? ''}',
            fmtNum(rows[i]['total_hours']),
            fmtNum(rows[i]['remaining_credit']),
            '${rows[i]['remaining_courses'] ?? ''}',
          ],
      ],
      emptyText: 'لا يوجد طلاب بهذا الحد.',
    );

/// تقرير صفحة المقررات (الاختصاص أو المشتركة) مع اسم الاختصاص المعتمد في الأعلى.
Future<void> writeCoursesPdf(
  String path, {
  required List<Map<String, Object?>> rows,
  required String major,
  required bool shared,
  bool withPlan = false,
}) =>
    _writeTablePdf(
      path,
      title: shared ? 'تقرير المقررات المشتركة' : 'تقرير المقررات',
      info: [
        'الاختصاص المعتمد: $major',
        if (shared) 'المقررات المشتركة: الأعداد من طلاب كل الاختصاصات في الملف',
        'عدد المقررات: ${rows.length}',
        'تاريخ التقرير: ${_date()}',
      ],
      cols: [
        PdfCol('#', pw.FixedColumnWidth(26), center: true),
        PdfCol('رمز المقرر', pw.FixedColumnWidth(80)),
        PdfCol('اسم المقرر', pw.FlexColumnWidth(5)),
        if (withPlan) PdfCol('الفصل', pw.FixedColumnWidth(50), center: true),
        if (withPlan) PdfCol('المستوى', pw.FixedColumnWidth(56), center: true),
        PdfCol('العدد الكلي', pw.FixedColumnWidth(70), center: true),
        PdfCol('العدد الفعلي', pw.FixedColumnWidth(70), center: true),
      ],
      rows: [
        for (var i = 0; i < rows.length; i++)
          [
            '${i + 1}',
            '${rows[i]['course_num'] ?? ''}',
            '${rows[i]['course_name'] ?? ''}',
            if (withPlan) '${rows[i]['semester'] ?? '—'}',
            if (withPlan) '${rows[i]['level'] ?? '—'}',
            '${rows[i]['total_students'] ?? 0}',
            '${rows[i]['actual_students'] ?? 0}',
          ],
      ],
    );

/// تقرير طلاب مقرر واحد: معلومات المقرر + الرقم الجامعي والاسم والساعات الكلية والسنة،
/// مع إحصائية عدد الطلاب في كل سنة.
Future<void> writeCourseStudentsPdf(
  String path, {
  required String courseNum,
  required String courseName,
  required bool actualOnly,
  required List<Map<String, Object?>> rows,
  required String major,
  required bool shared,
  required int total,
  required int actual,
  required bool yearsSet,
}) {
  final stats = yearStats(rows);
  return _writeTablePdf(
    path,
    title: 'طلاب المقرر: $courseNum - $courseName',
    info: [
      'الاختصاص المعتمد: $major',
      'العدد الكلي للمقرر: $total   |   العدد الفعلي: $actual',
      actualOnly ? 'القائمة: الطلاب الفعليون' : 'القائمة: كل الطلاب',
      'عدد الطلاب في القائمة: ${rows.length}',
      if (stats.isNotEmpty)
        'إحصائية السنوات: ${stats.map((e) => '${e.key}: ${e.value}').join('  |  ')}',
      yearsSet
          ? 'السنة محسوبة من الساعات حسب حدود الترفيع في الإعدادات'
          : 'السنة مأخوذة من ملف Excel (حدود الترفيع غير محددة)',
      'تاريخ التقرير: ${_date()}',
    ],
    cols: [
      PdfCol('#', pw.FixedColumnWidth(26), center: true),
      PdfCol('الرقم الجامعي', pw.FixedColumnWidth(80)),
      PdfCol('الاسم', pw.FlexColumnWidth(4)),
      PdfCol('الساعات الكلية', pw.FixedColumnWidth(70), center: true),
      PdfCol('السنة', pw.FixedColumnWidth(90)),
      if (shared) PdfCol('الاختصاص', pw.FlexColumnWidth(3)),
    ],
    rows: [
      for (var i = 0; i < rows.length; i++)
        [
          '${i + 1}',
          '${rows[i]['student_id'] ?? ''}',
          '${rows[i]['student_name'] ?? ''}',
          fmtNum(rows[i]['total_hours']),
          rowYearLabel(rows[i]),
          if (shared) '${rows[i]['last_major'] ?? ''}',
        ],
    ],
    emptyText: 'لا يوجد طلاب.',
  );
}
