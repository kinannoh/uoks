import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'db.dart';
import 'export.dart';
import 'importer.dart';
import 'logic.dart';
import 'report.dart';

// ---------- أدوات مشتركة ----------

void toast(BuildContext c, String msg, {bool error = false}) {
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(
    content: Text(msg),
    backgroundColor: error ? Colors.red.shade800 : null,
    duration: Duration(seconds: error ? 6 : 3),
  ));
}

String errText(Object e) => e is String ? e : 'حدث خطأ: $e';

Future<bool> confirm(BuildContext c, String title, String body,
    {String ok = 'تأكيد'}) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (_) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
        ],
      ),
    ),
  );
  return r == true;
}

/// يعرض مؤشر انتظار أثناء تنفيذ عملية طويلة.
Future<T?> busy<T>(BuildContext c, String msg, Future<T> Function() job) async {
  showDialog(
    context: c,
    barrierDismissible: false,
    builder: (_) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator()),
          const SizedBox(width: 16),
          Text(msg),
        ]),
      ),
    ),
  );
  try {
    return await job();
  } catch (e) {
    if (c.mounted) toast(c, errText(e), error: true);
    return null;
  } finally {
    if (c.mounted) Navigator.of(c, rootNavigator: true).pop();
  }
}

Widget pageTitle(String t, {List<Widget> actions = const []}) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(children: [
        Expanded(child: Text(t, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        ...actions,
      ]),
    );

/// يطلب من المستخدم مكان حفظ ملف PDF. null عند الإلغاء.
Future<String?> pickPdfPath(String name) async {
  final p = await FilePicker.platform.saveFile(
    dialogTitle: 'حفظ تقرير PDF',
    fileName: name,
    type: FileType.custom,
    allowedExtensions: ['pdf'],
  );
  if (p == null) return null;
  return p.toLowerCase().endsWith('.pdf') ? p : '$p.pdf';
}

void openFile(String path) {
  Process.start('explorer.exe', [path]); // يفتح بالبرنامج الافتراضي
}

Widget empty(String msg) => Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(msg, style: const TextStyle(color: Colors.black54, fontSize: 15)),
      ),
    );

Widget tableCard(List<DataColumn> cols, List<DataRow> rows) => Card(
      clipBehavior: Clip.antiAlias,
      child: SizedBox.expand(
        child: SingleChildScrollView(
          child: SizedBox(
            width: double.infinity,
            child: DataTable(
              columns: cols,
              rows: rows,
              headingRowHeight: 44,
              dataRowMinHeight: 38,
              dataRowMaxHeight: 52,
            ),
          ),
        ),
      ),
    );

// ---------- الملفات ----------

class FilesPage extends StatefulWidget {
  final VoidCallback onChanged;
  const FilesPage({super.key, required this.onChanged});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  List<Map<String, Object?>> files = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    files = await AppDb.db.query('excel_files', orderBy: 'id DESC');
    if (mounted) setState(() => loading = false);
  }

  Future<void> _import() async {
    final year = TextEditingController();
    final sem = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('استيراد ملف المتبقي'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: year,
                decoration: const InputDecoration(labelText: 'السنة الدراسية (مثال: 2026/2027)'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: sem,
                decoration: const InputDecoration(labelText: 'الفصل (مثال: الأول)'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('اختيار الملف')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    final path = pick?.files.single.path;
    if (path == null || !mounted) return;
    final res = await busy(context, 'جارٍ الاستيراد والحساب…',
        () => Importer.importFile(path, year.text, sem.text));
    if (res != null && mounted) {
      final n = await Logic.majorCount(res.major);
      if (!mounted) return;
      toast(
        context,
        n == 0
            ? 'تم استيراد ${res.rows} سجلًا، لكن لا يوجد طلاب باختصاص «${res.major}». عدّل الاختصاص المعتمد من الإعدادات.'
            : 'تم استيراد ${res.rows} سجلًا. الاختصاص المعتمد: ${res.major}',
        error: n == 0,
      );
      widget.onChanged();
    }
  }

  Future<void> _activate(int id) async {
    final res = await busy(context, 'جارٍ التفعيل…', () => Importer.activate(id));
    if (res != null && mounted) {
      toast(context, 'تم تفعيل الملف (${res.rows} سجلًا).');
      widget.onChanged();
    }
  }

  Future<void> _delete(Map<String, Object?> f) async {
    final active = f['is_active'] == 1;
    final ok = await confirm(
      context,
      'حذف الملف',
      active
          ? 'هذا الملف نشط. حذفه سيمسح بيانات الطلاب والمقررات الحالية أيضًا. '
              'تؤخذ نسخة احتياطية تلقائيًا قبل الحذف.'
          : 'سيُحذف الملف "${f['file_name']}" من البرنامج.',
      ok: 'حذف',
    );
    if (!ok || !mounted) return;
    final done = await busy(context, 'جارٍ الحذف…', () async {
      await Importer.delete(f['id'] as int);
      return true;
    });
    if (done == true && mounted) {
      toast(context, 'تم الحذف.');
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      pageTitle('ملفات المتبقي', actions: [
        FilledButton.icon(
          onPressed: _import,
          icon: const Icon(Icons.upload_file),
          label: const Text('استيراد ملف Excel'),
        ),
      ]),
      Expanded(
        child: files.isEmpty
            ? empty('لا توجد ملفات بعد. اضغط «استيراد ملف Excel» لبدء العمل.')
            : tableCard(const [
                DataColumn(label: Text('الملف')),
                DataColumn(label: Text('السنة')),
                DataColumn(label: Text('الفصل')),
                DataColumn(label: Text('تاريخ الاستيراد')),
                DataColumn(label: Text('الحالة')),
                DataColumn(label: Text('')),
              ], [
                for (final f in files)
                  DataRow(cells: [
                    DataCell(Text('${f['file_name']}')),
                    DataCell(Text('${f['academic_year']}')),
                    DataCell(Text('${f['semester']}')),
                    DataCell(Text('${f['uploaded_at']}')),
                    DataCell(f['is_active'] == 1
                        ? const Chip(label: Text('نشط'), visualDensity: VisualDensity.compact)
                        : const Text('—')),
                    DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                      if (f['is_active'] != 1)
                        TextButton(
                            onPressed: () => _activate(f['id'] as int),
                            child: const Text('تفعيل')),
                      IconButton(
                        tooltip: 'حذف',
                        onPressed: () => _delete(f),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ])),
                  ]),
              ]),
      ),
    ]);
  }
}

// ---------- المقررات ----------

class CoursesPage extends StatefulWidget {
  const CoursesPage({super.key});
  @override
  State<CoursesPage> createState() => _CoursesPageState();
}

class _CoursesPageState extends State<CoursesPage> {
  bool shared = false;
  String q = '';
  String major = '';
  bool hasPlan = false;
  bool forcePlan = false; // تفعيل الفصل والمستوى لاختصاص ليس له خطة بعد
  bool onlyMissing = false;
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _plan(Object? v) => v == null ? '—' : '$v';

  bool get showPlan => hasPlan || forcePlan;

  /// المقررات المعروضة (مع مرشّح «بدون فصل أو مستوى»).
  List<Map<String, Object?>> get shown => showPlan && onlyMissing
      ? rows.where((r) => r['level'] == null).toList()
      : rows;

  Future<void> _editPlan(Map<String, Object?> r) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PlanDialog(
        courseNum: '${r['course_num']}',
        courseName: '${r['course_name'] ?? ''}',
        semester: r['semester'] as int?,
        level: r['level'] as int?,
      ),
    );
    if (saved == true) {
      forcePlan = false;
      await _load();
    }
  }

  Future<void> _load() async {
    major = await Logic.major();
    hasPlan = await Logic.hasPlan();
    rows = await Logic.courses(shared: shared, query: q);
    if (mounted) setState(() {});
  }

  Future<void> _pdf() async {
    final path = await pickPdfPath(
        shared ? 'تقرير المقررات المشتركة.pdf' : 'تقرير المقررات.pdf');
    if (path == null || !mounted) return;
    final ok = await busy(context, 'جارٍ إنشاء التقرير…', () async {
      await writeCoursesPdf(path,
          rows: shown, major: major, shared: shared, withPlan: showPlan);
      return true;
    });
    if (ok == true && mounted) {
      toast(context, 'تم حفظ التقرير: $path');
      openFile(path);
    }
  }

  Future<void> _export() async {
    final path = await exportXlsx(
      suggestedName: shared ? 'المقررات المشتركة.xlsx' : 'المقررات.xlsx',
      headers: [
        'رمز المقرر',
        'اسم المقرر',
        if (showPlan) 'الفصل',
        if (showPlan) 'المستوى',
        'العدد الكلي',
        'العدد الفعلي',
      ],
      rows: [
        for (final r in shown)
          [
            r['course_num'],
            r['course_name'],
            if (showPlan) r['semester'],
            if (showPlan) r['level'],
            r['total_students'],
            r['actual_students'],
          ]
      ],
    );
    if (path != null && mounted) toast(context, 'تم الحفظ: $path');
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      pageTitle('المقررات', actions: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('مقررات الاختصاص')),
            ButtonSegment(value: true, label: Text('المشتركة')),
          ],
          selected: {shared},
          onSelectionChanged: (s) {
            shared = s.first;
            _load();
          },
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          onPressed: shown.isEmpty ? null : _pdf,
          icon: const Icon(Icons.picture_as_pdf),
          label: const Text('تقرير PDF'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: shown.isEmpty ? null : _export,
          icon: const Icon(Icons.download),
          label: const Text('تصدير Excel'),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text('الاختصاص المعتمد: $major',
            style: const TextStyle(color: Colors.black54)),
      ),
      SizedBox(
        width: 360,
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'ابحث برمز المقرر أو اسمه',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(),
          ),
          onChanged: (v) {
            q = v;
            _load();
          },
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        if (showPlan) ...[
          FilterChip(
            label: Text(
                'بدون فصل أو مستوى (${rows.where((r) => r['level'] == null).length})'),
            selected: onlyMissing,
            onSelected: (v) => setState(() => onlyMissing = v),
          ),
          const SizedBox(width: 12),
          const Text('اضغط أيقونة القلم في آخر السطر لتحديد الفصل والمستوى.',
              style: TextStyle(color: Colors.black54)),
        ] else
          OutlinedButton.icon(
            onPressed: () => setState(() => forcePlan = true),
            icon: const Icon(Icons.edit_calendar_outlined),
            label: const Text('إضافة الفصل والمستوى'),
          ),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: shown.isEmpty
            ? empty(q.isEmpty
                ? 'لا توجد بيانات. استورد ملفًا من صفحة «الملفات».'
                : 'لا توجد نتائج مطابقة.')
            : tableCard([
                const DataColumn(label: Text('الرمز')),
                const DataColumn(label: Text('المقرر')),
                if (showPlan) const DataColumn(label: Text('الفصل')),
                if (showPlan) const DataColumn(label: Text('المستوى')),
                const DataColumn(label: Text('الكلي'), numeric: true),
                const DataColumn(label: Text('الفعلي'), numeric: true),
                if (showPlan) const DataColumn(label: Text('')),
              ], [
                for (final r in shown)
                  DataRow(
                    onSelectChanged: (_) => showDialog(
                      context: context,
                      builder: (_) => CourseStudentsDialog(
                        courseNum: r['course_num'] as String,
                        courseName: '${r['course_name'] ?? ''}',
                        shared: shared,
                        total: (r['total_students'] as num?)?.toInt() ?? 0,
                        actual: (r['actual_students'] as num?)?.toInt() ?? 0,
                        plan: showPlan && r['level'] != null
                            ? 'الفصل ${r['semester']} — المستوى ${r['level']}'
                            : null,
                      ),
                    ),
                    cells: [
                      DataCell(Text('${r['course_num']}')),
                      DataCell(Text('${r['course_name'] ?? ''}')),
                      if (showPlan) DataCell(Text(_plan(r['semester']))),
                      if (showPlan) DataCell(Text(_plan(r['level']))),
                      DataCell(Text('${r['total_students']}')),
                      DataCell(Text('${r['actual_students']}',
                          style: const TextStyle(fontWeight: FontWeight.w700))),
                      if (showPlan)
                        DataCell(IconButton(
                          tooltip: 'تعديل الفصل والمستوى',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _editPlan(r),
                        )),
                    ],
                  ),
              ]),
      ),
    ]);
  }
}

class _PlanDialog extends StatefulWidget {
  final String courseNum, courseName;
  final int? semester, level;
  const _PlanDialog({
    required this.courseNum,
    required this.courseName,
    this.semester,
    this.level,
  });
  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  late int semester = widget.semester ?? 1;
  late final level = TextEditingController(text: widget.level?.toString() ?? '');
  String? error;

  Future<void> _save() async {
    final lv = int.tryParse(level.text.trim());
    if (lv == null) {
      setState(() => error = 'أدخل المستوى كرقم صحيح');
      return;
    }
    try {
      await Logic.savePlan(widget.courseNum, semester, lv);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => error = errText(e));
    }
  }

  Future<void> _clear() async {
    await Logic.deletePlan(widget.courseNum);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('${widget.courseNum} — ${widget.courseName}'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int>(
              value: semester,
              decoration: const InputDecoration(labelText: 'الفصل'),
              items: const [
                DropdownMenuItem(value: 1, child: Text('1')),
                DropdownMenuItem(value: 2, child: Text('2')),
                DropdownMenuItem(value: 3, child: Text('3 (صيفي)')),
              ],
              onChanged: (v) => setState(() => semester = v ?? 1),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: level,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'المستوى (رقم)'),
              onSubmitted: (_) => _save(),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(error!, style: TextStyle(color: Colors.red.shade800)),
              ),
          ]),
        ),
        actions: [
          if (widget.level != null)
            TextButton(onPressed: _clear, child: const Text('حذف')),
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء')),
          FilledButton(onPressed: _save, child: const Text('حفظ')),
        ],
      ),
    );
  }
}

class CourseStudentsDialog extends StatefulWidget {
  final String courseNum, courseName;
  final bool shared;
  final int total, actual;
  final String? plan; // مثل: الفصل 2 — المستوى 4
  const CourseStudentsDialog({
    super.key,
    required this.courseNum,
    required this.courseName,
    required this.shared,
    required this.total,
    required this.actual,
    this.plan,
  });
  @override
  State<CourseStudentsDialog> createState() => _CourseStudentsDialogState();
}

class _CourseStudentsDialogState extends State<CourseStudentsDialog> {
  bool actualOnly = true;
  bool yearsSet = false;
  String major = '';
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    major = await Logic.major();
    yearsSet = (await Logic.yearThresholds(major)).isNotEmpty;
    final r = await Logic.students(widget.courseNum,
        actualOnly: actualOnly, shared: widget.shared);
    rows = sortByYear(r);
    if (mounted) setState(() {});
  }

  Future<void> _export() async {
    final path = await exportXlsx(
      suggestedName: '${widget.courseNum} ${actualOnly ? 'الفعلي' : 'الكلي'}.xlsx',
      headers: [
        'الرقم الجامعي',
        'الاسم',
        'الساعات الكلية',
        'السنة الدراسية',
        if (widget.shared) 'الاختصاص',
      ],
      rows: [
        for (final r in rows)
          [
            r['student_id'],
            r['student_name'],
            r['total_hours'],
            rowYearLabel(r),
            if (widget.shared) r['last_major'],
          ]
      ],
    );
    if (path != null && mounted) toast(context, 'تم الحفظ: $path');
  }

  Future<void> _pdf() async {
    final path = await pickPdfPath(
        '${widget.courseNum} ${actualOnly ? 'الفعلي' : 'الكلي'}.pdf');
    if (path == null || !mounted) return;
    final ok = await busy(context, 'جارٍ إنشاء التقرير…', () async {
      await writeCourseStudentsPdf(path,
          courseNum: widget.courseNum,
          courseName: widget.courseName,
          actualOnly: actualOnly,
          rows: rows,
          major: major,
          shared: widget.shared,
          total: widget.total,
          actual: widget.actual,
          yearsSet: yearsSet);
      return true;
    });
    if (ok == true && mounted) {
      toast(context, 'تم حفظ التقرير: $path');
      openFile(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = yearStats(rows);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        child: SizedBox(
          width: 900,
          height: 640,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${widget.courseNum} — ${widget.courseName}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                'الاختصاص المعتمد: $major   |   ${widget.plan == null ? '' : '${widget.plan}   |   '}العدد الكلي للمقرر: ${widget.total}   |   العدد الفعلي: ${widget.actual}',
                style: const TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 10),
              Row(children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('الفعليون')),
                    ButtonSegment(value: false, label: Text('الكلي')),
                  ],
                  selected: {actualOnly},
                  onSelectionChanged: (s) {
                    actualOnly = s.first;
                    _load();
                  },
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: rows.isEmpty ? null : _pdf,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('PDF'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: rows.isEmpty ? null : _export,
                  icon: const Icon(Icons.download),
                  label: const Text('Excel'),
                ),
                const SizedBox(width: 8),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق')),
              ]),
              const SizedBox(height: 10),
              // إحصائية عدد الطلاب في كل سنة دراسية
              Wrap(spacing: 8, runSpacing: 6, children: [
                Chip(
                  label: Text('الطلاب في القائمة: ${rows.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                ),
                for (final e in stats)
                  Chip(
                    label: Text('${e.key}: ${e.value}'),
                    visualDensity: VisualDensity.compact,
                  ),
              ]),
              if (!yearsSet)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'حدود الترفيع غير محددة، فالسنة مأخوذة من ملف Excel. حدّدها من صفحة الإعدادات.',
                    style: TextStyle(color: Color(0xFFB7791F)),
                  ),
                )
              else if (widget.shared)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'السنة تُحسب من الساعات لطلاب الاختصاص المعتمد فقط، وطلاب الاختصاصات الأخرى سنتهم من الملف.',
                    style: TextStyle(color: Colors.black54),
                  ),
                ),
              const SizedBox(height: 10),
              Expanded(
                child: rows.isEmpty
                    ? empty('لا يوجد طلاب.')
                    : tableCard([
                        const DataColumn(label: Text('الرقم الجامعي')),
                        const DataColumn(label: Text('الاسم')),
                        const DataColumn(label: Text('الساعات الكلية'), numeric: true),
                        const DataColumn(label: Text('السنة')),
                        if (widget.shared) const DataColumn(label: Text('الاختصاص')),
                      ], [
                        for (final r in rows)
                          DataRow(cells: [
                            DataCell(Text('${r['student_id']}')),
                            DataCell(Text('${r['student_name'] ?? ''}')),
                            DataCell(Text(fmtNum(r['total_hours']))),
                            DataCell(Text(rowYearLabel(r))),
                            if (widget.shared) DataCell(Text('${r['last_major'] ?? ''}')),
                          ]),
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------- المتطلبات ----------

const _typeLabels = {
  1: 'مقرر سابق أو أكثر',
  2: 'عدد ساعات فقط',
  3: 'ساعات + مقرر سابق',
};

class RequirementsPage extends StatefulWidget {
  final VoidCallback onChanged;
  const RequirementsPage({super.key, required this.onChanged});
  @override
  State<RequirementsPage> createState() => _RequirementsPageState();
}

class _RequirementsPageState extends State<RequirementsPage> {
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    rows = await Logic.requirements();
    if (mounted) setState(() {});
  }

  String _desc(Map<String, Object?> r) {
    final b = [r['b1'], r['b2'], r['b3']]
        .where((e) => e != null && '$e'.isNotEmpty)
        .map((e) => '$e')
        .toList();
    switch (r['req_type']) {
      case 1:
        return b.join('، ');
      case 2:
        return '${r['b1']} ساعة';
      default:
        return '${r['b1']} + ${r['b2']} ساعة';
    }
  }

  Future<void> _edit([Map<String, Object?>? r]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _RequirementDialog(row: r),
    );
    if (saved == true) {
      await _load();
      widget.onChanged();
    }
  }

  Future<void> _delete(Map<String, Object?> r) async {
    if (!await confirm(context, 'حذف المتطلب', 'حذف متطلب ${r['course_num']}؟', ok: 'حذف')) {
      return;
    }
    await Logic.deleteRequirement(r['id'] as int);
    await _load();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      pageTitle('متطلبات المقررات', actions: [
        FilledButton.icon(
          onPressed: () => _edit(),
          icon: const Icon(Icons.add),
          label: const Text('إضافة متطلب'),
        ),
      ]),
      Expanded(
        child: rows.isEmpty
            ? empty('لا توجد متطلبات. المقرر بلا متطلب يُحسب فعليوه كل طلاب الاختصاص.')
            : tableCard(const [
                DataColumn(label: Text('المقرر')),
                DataColumn(label: Text('النوع')),
                DataColumn(label: Text('الشرط')),
                DataColumn(label: Text('')),
              ], [
                for (final r in rows)
                  DataRow(cells: [
                    DataCell(Text('${r['course_num']}')),
                    DataCell(Text(_typeLabels[r['req_type']] ?? '')),
                    DataCell(Text(_desc(r))),
                    DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          tooltip: 'تعديل',
                          onPressed: () => _edit(r),
                          icon: const Icon(Icons.edit_outlined)),
                      IconButton(
                          tooltip: 'حذف',
                          onPressed: () => _delete(r),
                          icon: const Icon(Icons.delete_outline)),
                    ])),
                  ]),
              ]),
      ),
    ]);
  }
}

class _RequirementDialog extends StatefulWidget {
  final Map<String, Object?>? row;
  const _RequirementDialog({this.row});
  @override
  State<_RequirementDialog> createState() => _RequirementDialogState();
}

class _RequirementDialogState extends State<_RequirementDialog> {
  late int type = (widget.row?['req_type'] as int?) ?? 1;
  late final num_ = TextEditingController(text: '${widget.row?['course_num'] ?? ''}');
  late final b1 = TextEditingController(text: '${widget.row?['b1'] ?? ''}');
  late final b2 = TextEditingController(text: '${widget.row?['b2'] ?? ''}');
  late final b3 = TextEditingController(text: '${widget.row?['b3'] ?? ''}');
  String? error;

  Future<void> _save() async {
    try {
      await Logic.saveRequirement(
        id: widget.row?['id'] as int?,
        courseNum: num_.text,
        type: type,
        b1: b1.text,
        b2: type == 1 ? b2.text : (type == 3 ? b2.text : ''),
        b3: type == 1 ? b3.text : '',
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => error = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(widget.row == null ? 'إضافة متطلب' : 'تعديل متطلب'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: num_,
              decoration: const InputDecoration(labelText: 'رمز المقرر'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              value: type,
              decoration: const InputDecoration(labelText: 'نوع المتطلب'),
              items: [
                for (final e in _typeLabels.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => type = v ?? 1),
            ),
            const SizedBox(height: 6),
            if (type == 1) ...[
              TextField(controller: b1, decoration: const InputDecoration(labelText: 'مقرر سابق 1')),
              TextField(controller: b2, decoration: const InputDecoration(labelText: 'مقرر سابق 2 (اختياري)')),
              TextField(controller: b3, decoration: const InputDecoration(labelText: 'مقرر سابق 3 (اختياري)')),
            ],
            if (type == 2)
              TextField(
                controller: b1,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الحد الأدنى للساعات'),
              ),
            if (type == 3) ...[
              TextField(controller: b1, decoration: const InputDecoration(labelText: 'رمز المقرر السابق')),
              TextField(
                controller: b2,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الحد الأدنى للساعات'),
              ),
            ],
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(error!, style: TextStyle(color: Colors.red.shade800)),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: _save, child: const Text('حفظ')),
        ],
      ),
    );
  }
}

// ---------- المقررات المشتركة ----------

class SharedPage extends StatefulWidget {
  final VoidCallback onChanged;
  const SharedPage({super.key, required this.onChanged});
  @override
  State<SharedPage> createState() => _SharedPageState();
}

class _SharedPageState extends State<SharedPage> {
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    rows = await Logic.sharedList();
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final num_ = TextEditingController();
    final name = TextEditingController();
    String? error;
    await showDialog(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة مقرر مشترك'),
            content: SizedBox(
              width: 380,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: num_, decoration: const InputDecoration(labelText: 'رمز المقرر')),
                TextField(
                    controller: name,
                    decoration: const InputDecoration(
                        labelText: 'اسم المقرر (يُؤخذ من البيانات إن تُرك فارغًا)')),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(error!, style: TextStyle(color: Colors.red.shade800)),
                  ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () async {
                  try {
                    await Logic.addShared(num_.text, name.text);
                    if (d.mounted) Navigator.pop(d);
                  } catch (e) {
                    setS(() => error = errText(e));
                  }
                },
                child: const Text('إضافة'),
              ),
            ],
          ),
        ),
      ),
    );
    await _load();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      pageTitle('المقررات المشتركة', actions: [
        FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('إضافة مقرر')),
      ]),
      const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text('تُحسب أعداد هذه المقررات من طلاب كل الاختصاصات في الملف المفعّل.',
            style: TextStyle(color: Colors.black54)),
      ),
      Expanded(
        child: rows.isEmpty
            ? empty('لا توجد مقررات مشتركة.')
            : tableCard(const [
                DataColumn(label: Text('الرمز')),
                DataColumn(label: Text('المقرر')),
                DataColumn(label: Text('')),
              ], [
                for (final r in rows)
                  DataRow(cells: [
                    DataCell(Text('${r['course_num']}')),
                    DataCell(Text('${r['course_name'] ?? ''}')),
                    DataCell(IconButton(
                      tooltip: 'حذف',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await Logic.deleteShared(r['id'] as int);
                        await _load();
                        widget.onChanged();
                      },
                    )),
                  ]),
              ]),
      ),
    ]);
  }
}

// ---------- الخريجون ----------

class GraduatesPage extends StatefulWidget {
  const GraduatesPage({super.key});
  @override
  State<GraduatesPage> createState() => _GraduatesPageState();
}

class _GraduatesPageState extends State<GraduatesPage> {
  final hours = TextEditingController(text: '150');
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    rows = await Logic.graduates(int.tryParse(hours.text) ?? 150);
    if (mounted) setState(() {});
  }

  Future<void> _pdf() async {
    final major = await Logic.major();
    final path = await pickPdfPath('تقرير الخريجين.pdf');
    if (path == null || !mounted) return;
    final ok = await busy(context, 'جارٍ إنشاء التقرير…', () async {
      await writeGraduatesPdf(path,
          rows: rows,
          minHours: int.tryParse(hours.text) ?? 150,
          major: major);
      return true;
    });
    if (ok == true && mounted) {
      toast(context, 'تم حفظ التقرير: $path');
      openFile(path);
    }
  }

  Future<void> _export() async {
    final path = await exportXlsx(
      suggestedName: 'الخريجون المحتملون.xlsx',
      headers: const ['الرقم الجامعي', 'الاسم', 'الساعات', 'ساعات المتبقي', 'المقررات المتبقية'],
      rows: [
        for (final r in rows)
          [r['student_id'], r['student_name'], r['total_hours'], r['remaining_credit'], r['remaining_courses']]
      ],
    );
    if (path != null && mounted) toast(context, 'تم الحفظ: $path');
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      pageTitle('الخريجون المحتملون', actions: [
        FilledButton.icon(
          onPressed: rows.isEmpty ? null : _pdf,
          icon: const Icon(Icons.picture_as_pdf),
          label: const Text('تقرير PDF'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: rows.isEmpty ? null : _export,
          icon: const Icon(Icons.download),
          label: const Text('تصدير Excel'),
        ),
      ]),
      Row(children: [
        SizedBox(
          width: 220,
          child: TextField(
            controller: hours,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'الحد الأدنى للساعات',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => _load(),
          ),
        ),
        const SizedBox(width: 16),
        Text('${rows.length} طالبًا'),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: rows.isEmpty
            ? empty('لا يوجد طلاب بهذا الحد.')
            : tableCard(const [
                DataColumn(label: Text('الرقم الجامعي')),
                DataColumn(label: Text('الاسم')),
                DataColumn(label: Text('الساعات'), numeric: true),
                DataColumn(label: Text('المتبقي'), numeric: true),
                DataColumn(label: Text('المقررات المتبقية')),
              ], [
                for (final r in rows)
                  DataRow(cells: [
                    DataCell(Text('${r['student_id']}')),
                    DataCell(Text('${r['student_name'] ?? ''}')),
                    DataCell(Text(fmtNum(r['total_hours']))),
                    DataCell(Text(fmtNum(r['remaining_credit']))),
                    DataCell(SizedBox(
                      width: 420,
                      child: Text('${r['remaining_courses'] ?? ''}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                    )),
                  ]),
              ]),
      ),
    ]);
  }
}

// ---------- الإعدادات ----------

class SettingsPage extends StatefulWidget {
  final VoidCallback onChanged;
  const SettingsPage({super.key, required this.onChanged});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final majorCtrl = TextEditingController();
  final yearCtrls = List.generate(4, (_) => TextEditingController());
  List<Map<String, Object?>> found = [];
  String current = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    current = await Logic.major();
    majorCtrl.text = current;
    found = await Logic.majorsWithCount();
    await _loadYears();
    if (mounted) setState(() {});
  }

  Future<void> _loadYears() async {
    final t = await Logic.yearThresholds(current);
    for (var i = 0; i < yearCtrls.length; i++) {
      yearCtrls[i].text = i < t.length ? '${t[i]}' : '';
    }
  }

  Future<void> _saveYears() async {
    final vals = yearCtrls.map((c) => c.text.trim()).toList();
    final t = <int>[];
    try {
      var ended = false;
      for (final v in vals) {
        if (v.isEmpty) {
          ended = true;
          continue;
        }
        if (ended) throw 'لا تترك سنة فارغة بين سنتين محددتين.';
        final n = int.tryParse(v);
        if (n == null) throw 'أدخل أرقامًا صحيحة فقط في حقول الساعات.';
        t.add(n);
      }
      await Logic.saveYearThresholds(current, t);
    } catch (e) {
      toast(context, errText(e), error: true);
      return;
    }
    if (!mounted) return;
    toast(
      context,
      t.isEmpty
          ? 'أُلغيت حدود السنوات، وستؤخذ السنة من ملف Excel.'
          : 'تم حفظ حدود السنوات للاختصاص «$current».',
    );
    widget.onChanged();
  }

  Future<void> _applyMajor() async {
    final m = majorCtrl.text.trim();
    if (m.isEmpty) {
      toast(context, 'اكتب اسم الاختصاص أولًا.', error: true);
      return;
    }
    await AppDb.setSetting('major', m);
    await busy(context, 'جارٍ إعادة الحساب…', () => Logic.recompute());
    final n = await Logic.majorCount(m);
    if (!mounted) return;
    setState(() => current = m);
    await _loadYears();
    if (!mounted) return;
    toast(
      context,
      n == 0
          ? 'اعتُمد «$m» لكن لا يوجد طلاب بهذا الاسم في الملف الحالي. تأكد من كتابته مطابقًا لعمود LAST_MAJOR.'
          : 'تم اعتماد الاختصاص «$m» ($n طالبًا).',
      error: n == 0,
    );
    widget.onChanged();
  }

  Future<void> _backup() async {
    final p = await AppDb.backup();
    if (mounted) toast(context, 'تم حفظ النسخة: $p');
  }

  Future<void> _restore() async {
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['db'],
      initialDirectory: AppDb.backupsDir,
    );
    final path = pick?.files.single.path;
    if (path == null || !mounted) return;
    if (!await confirm(context, 'استرجاع نسخة احتياطية',
        'ستُستبدل كل البيانات الحالية بمحتوى النسخة المختارة. تؤخذ نسخة من الحالة الحالية قبل ذلك.',
        ok: 'استرجاع')) {
      return;
    }
    final ok = await busy(context, 'جارٍ الاسترجاع…', () async {
      await AppDb.restore(path);
      return true;
    });
    if (ok == true && mounted) {
      toast(context, 'تم الاسترجاع.');
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(children: [
      pageTitle('الإعدادات'),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('الاختصاص المعتمد', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text(
                'اكتب اسم الاختصاص كما هو في عمود LAST_MAJOR. تُحسب أعداد «مقررات الاختصاص» لطلابه فقط، '
                'وهذا يسمح برفع ملف فيه عدة اختصاصات وتحديد المطلوب منها.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 12),
            Row(children: [
              SizedBox(
                width: 380,
                child: TextField(
                  controller: majorCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الاختصاص',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _applyMajor(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(onPressed: _applyMajor, child: const Text('اعتماد')),
            ]),
            const SizedBox(height: 6),
            Text('المعتمد حاليًا: $current', style: const TextStyle(color: Colors.black54)),
            if (found.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('الاختصاصات الموجودة في الملف الحالي (اضغط على اسم لنسخه إلى الحقل):'),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final f in found)
                  ActionChip(
                    label: Text('${f['m']}  (${f['c']})'),
                    onPressed: () => setState(() => majorCtrl.text = '${f['m']}'),
                  ),
              ]),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('حدود الترفيع للاختصاص «$current»',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text(
                'اكتب أقل عدد من الساعات الكلية (المنجزة + المسجلة) يصل إليه الطالب ليصبح في كل سنة. '
                'السنة الأولى تبدأ من 0 ساعة. اترك الحقول الأخيرة فارغة إن كان عدد السنوات أقل. '
                'الحدود محفوظة لكل اختصاص على حدة، وتُستخدم لتحديد سنة الطالب في صفحة المقررات.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (var i = 0; i < yearCtrls.length; i++)
                SizedBox(
                  width: 230,
                  child: TextField(
                    controller: yearCtrls[i],
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'بداية ${yearName(i + 2)} (ساعة)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton(onPressed: _saveYears, child: const Text('حفظ الحدود')),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('إن تُركت كل الحقول فارغة تؤخذ السنة من ملف Excel.',
                    style: TextStyle(color: Colors.black54)),
              ),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('النسخ الاحتياطي', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('تؤخذ نسخة تلقائيًا قبل كل استيراد أو تفعيل أو حذف.\nالمجلد: ${AppDb.backupsDir}',
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton.icon(
                  onPressed: _backup,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('نسخة احتياطية الآن')),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                  onPressed: _restore,
                  icon: const Icon(Icons.restore),
                  label: const Text('استرجاع من نسخة')),
            ]),
          ]),
        ),
      ),
    ]);
  }
}
