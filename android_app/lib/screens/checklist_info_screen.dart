import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/survival_guides.dart';

/// Layar checklist perlengkapan pendakian & informasi etika/regulasi gunung.
class ChecklistInfoScreen extends StatefulWidget {
  const ChecklistInfoScreen({super.key});

  @override
  State<ChecklistInfoScreen> createState() => _ChecklistInfoScreenState();
}

class _ChecklistInfoScreenState extends State<ChecklistInfoScreen> {
  static const String _checkedKey = 'hiking_checklist_checked';
  Set<String> _checkedItems = {};
  int _quoteIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadChecklist();
  }

  Future<void> _loadChecklist() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_checkedKey) ?? const <String>[];
    if (!mounted) return;
    setState(() => _checkedItems = saved.toSet());
  }

  Future<void> _toggleItem(String item, bool checked) async {
    final next = Set<String>.from(_checkedItems);
    if (checked) {
      next.add(item);
    } else {
      next.remove(item);
    }
    setState(() => _checkedItems = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_checkedKey, next.toList());
  }

  Future<void> _resetChecklist() async {
    setState(() => _checkedItems = {});
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_checkedKey);
  }

  @override
  Widget build(BuildContext context) {
    final totalItems = hikingChecklistCategories.fold<int>(
      0,
      (sum, c) => sum + c.items.length,
    );
    final doneCount = _checkedItems.length;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Checklist & Info Pendakian'),
        actions: [
          if (doneCount > 0)
            TextButton(
              onPressed: _resetChecklist,
              child: const Text('Reset'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            color: theme.colorScheme.primaryContainer.withOpacity(0.55),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Kesiapan Perlengkapan',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '$doneCount / $totalItems siap',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: totalItems == 0 ? 0 : doneCount / totalItems,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final category in hikingChecklistCategories)
            Card(
              elevation: 1,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: ExpansionTile(
                initiallyExpanded: category == hikingChecklistCategories.first,
                leading: Icon(category.icon, color: const Color(0xFF1B5E20)),
                title: Text(
                  category.title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                children: [
                  for (final item in category.items)
                    CheckboxListTile(
                      value: _checkedItems.contains(item),
                      onChanged: (val) => _toggleItem(item, val ?? false),
                      title: Text(item, style: const TextStyle(fontSize: 14)),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'Etika & Informasi Penting Pendakian',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          for (final info in hikingEthicsInfo)
            Card(
              elevation: 1,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                leading: const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFF1B5E20),
                ),
                title: Text(
                  info.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(info.detail),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFFE8F5E9),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFC8E6C9)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Kata-Kata Alam',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1B5E20),
                        ),
                      ),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _quoteIndex =
                                    (_quoteIndex + 1) % natureQuotes.length;
                              });
                            },
                            child: const Text('Ganti'),
                          ),
                          IconButton(
                            tooltip: 'Salin Kata Alam',
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            onPressed: () async {
                              final q = natureQuotes[_quoteIndex];
                              await Clipboard.setData(
                                ClipboardData(
                                  text: '"${q.quote}" — ${q.author}',
                                ),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Kata alam disalin!'),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                  Text(
                    '"${natureQuotes[_quoteIndex].quote}"',
                    style: const TextStyle(
                      fontStyle: FontStyle.italic,
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '— ${natureQuotes[_quoteIndex].author}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
