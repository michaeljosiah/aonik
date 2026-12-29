import 'package:flutter/material.dart';

import '../shared/widgets/payabo_button.dart';
import 'statement.dart';
import 'workspace.dart';

Future<String?> pickCategory(BuildContext context, Workspace w,
    {bool manage = false, bool expensesOnly = false}) {
  var query = '';
  return showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (ctx, redraw) {
            final names = [
              ...w.customCategories,
              ...w.categoryNames.where((v) => !w.customCategories.contains(v))
            ]
                .where((v) =>
                    normalise(v).contains(query) &&
                    (!expensesOnly || w.expenseCategory(v)))
                .toList();
            return AlertDialog(
                title: const Text('Categories'),
                content: SizedBox(
                    width: 450,
                    height: 420,
                    child: Column(children: [
                      TextField(
                          autofocus: true,
                          decoration: const InputDecoration(
                              hintText: 'Search categories and subcategories',
                              prefixIcon: Icon(Icons.search)),
                          onChanged: (s) => redraw(() => query = normalise(s))),
                      const SizedBox(height: 8),
                      Text(expensesOnly
                          ? '${names.length} spending categories'
                          : '${stockCategories.length} stock categories · ${stockCategories.values.fold<int>(0, (n, items) => n + items.length)} subcategories · ${w.customCategories.length} custom'),
                      Expanded(
                          child: ListView.builder(
                              itemCount: names.length,
                              itemBuilder: (_, i) {
                                final label = names[i];
                                return ListTile(
                                    dense: true,
                                    leading: Icon(
                                        label.contains(categorySeparator)
                                            ? Icons.subdirectory_arrow_right
                                            : Icons.folder_outlined,
                                        size: 18),
                                    title: Text(label),
                                    trailing: w.customCategories.contains(label)
                                        ? const Text('Custom')
                                        : null,
                                    enabled: !isPlaceholderCategory(label),
                                    onTap: () => Navigator.pop(dialog, label));
                              }))
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Close')),
                  if (manage)
                    FilledButton(
                        onPressed: () => Navigator.pop(dialog, ''),
                        child: const Text('New category'))
                ]);
          }));
}

Future<bool> confirm(BuildContext context, String title, String message,
        String action) async =>
    await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                scrollable: true,
                title: Text(title),
                content: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Text(message)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Cancel')),
                  PayaboButton(
                      label: action,
                      onPressed: () => Navigator.pop(c, true),
                      expand: false,
                      size: PayaboButtonSize.sm)
                ])) ??
    false;

class Field {
  const Field(this.label,
      {this.initial = '',
      this.optional = false,
      this.options,
      this.amount = false,
      this.allowZero = false,
      this.signed = false,
      this.secret = false,
      this.check});
  final String label;
  final String initial;
  final List<String>? options;
  final bool optional, amount, allowZero, signed, secret;
  final String? Function(String)? check;
}

Future<List<String>?> ask(
    BuildContext context, String title, List<Field> fields,
    {String? note, String action = 'Save'}) async {
  final values = fields.map((e) => e.initial).toList();
  final key = GlobalKey<FormState>();
  return showDialog<List<String>>(
      context: context,
      builder: (c) => AlertDialog(
            title: Text(title),
            scrollable: true,
            content: SizedBox(
                width: 430,
                child: Form(
                    key: key,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (note != null)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(note)),
                      for (final (i, f) in fields.indexed)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: f.options == null
                                ? TextFormField(
                                    initialValue: f.initial,
                                    obscureText: f.secret,
                                    enableSuggestions: false,
                                    autocorrect: false,
                                    decoration: InputDecoration(
                                        labelText: f.label,
                                        floatingLabelBehavior:
                                            FloatingLabelBehavior.always),
                                    onChanged: (s) =>
                                        values[i] = f.secret ? s : s.trim(),
                                    validator: (s) {
                                      final v = s?.trim() ?? '';
                                      if (v.isEmpty) {
                                        return f.optional ? null : 'Required';
                                      }
                                      if (v.length > 160) {
                                        return 'Use 160 characters or fewer';
                                      }
                                      if (f.amount) {
                                        final n = parsePence(v);
                                        if (n == null ||
                                            (!f.signed && n < 0) ||
                                            (!f.allowZero && n == 0)) {
                                          return 'Enter a valid amount in pounds';
                                        }
                                      }
                                      return f.check?.call(v);
                                    })
                                : DropdownButtonFormField<String>(
                                    initialValue: f.initial,
                                    decoration:
                                        InputDecoration(labelText: f.label),
                                    isExpanded: true,
                                    items: [
                                      for (final choice in f.options!)
                                        DropdownMenuItem(
                                            value: choice,
                                            child: Text(choice,
                                                overflow:
                                                    TextOverflow.ellipsis))
                                    ],
                                    onChanged: (s) => values[i] = s!,
                                  )),
                    ]))),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text('Cancel')),
              PayaboButton(
                  label: action,
                  size: PayaboButtonSize.sm,
                  expand: false,
                  onPressed: () {
                    if (key.currentState!.validate()) Navigator.pop(c, values);
                  })
            ],
          ));
}

void notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String decimal(int value) =>
    '${value < 0 ? "-" : ""}${value.abs() ~/ 100}.${(value.abs() % 100).toString().padLeft(2, "0")}';
String? validateDate(String s) {
  final d = DateTime.tryParse(s);
  return d != null && d.toIso8601String().substring(0, 10) == s
      ? null
      : 'Use a valid YYYY-MM-DD date';
}
