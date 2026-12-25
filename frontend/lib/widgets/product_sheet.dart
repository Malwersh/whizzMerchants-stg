import 'package:flutter/material.dart';

import '../core/theme/whizz_colors.dart';

Future<T?> showProductSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: WhizzColors.white,
      constraints: const BoxConstraints(maxWidth: 580),
      builder: (context) => SafeArea(
        top: false,
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                          )),
                ),
                Builder(builder: builder),
              ],
            ),
          ),
        ),
      ),
    );

String normalizeProductSearch(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[ً-ٟـ]'), '')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ى', 'ي')
    .trim();

class ProductSheetField extends StatelessWidget {
  final String label;
  final String? value;
  final Map<String, String> options;
  final ValueChanged<String>? onChanged;
  final Map<String, String> optionGroups;
  final String? searchHint;
  final String? helperText;
  final String? createLabel;
  final VoidCallback? onCreate;
  final String? Function(String?)? validator;

  const ProductSheetField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.validator,
    this.optionGroups = const {},
    this.searchHint,
    this.helperText,
    this.createLabel,
    this.onCreate,
  });

  @override
  Widget build(BuildContext context) => FormField<String>(
        key: ValueKey(value),
        initialValue: options.containsKey(value) ? value : null,
        validator: validator,
        builder: (field) => InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onChanged == null || (options.isEmpty && onCreate == null)
              ? null
              : () async {
                  FocusScope.of(context).unfocus();
                  var query = '';
                  final selected = await showProductSheet<Object>(
                    context,
                    title: label,
                    builder: (_) => StatefulBuilder(
                      builder: (sheetContext, update) {
                        final groups =
                            <String, List<MapEntry<String, String>>>{};
                        for (final option in options.entries) {
                          if (!normalizeProductSearch(option.value)
                              .contains(query)) continue;
                          final group = optionGroups[option.key] ?? '';
                          (groups[group] ??= []).add(option);
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (searchHint != null)
                              TextField(
                                decoration: InputDecoration(
                                  hintText: searchHint,
                                  prefixIcon: const Icon(Icons.search),
                                ),
                                onChanged: (text) => update(
                                  () => query = normalizeProductSearch(text),
                                ),
                              ),
                            if (createLabel != null && onCreate != null)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  icon: const Icon(Icons.add),
                                  label: Text(createLabel!),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, true),
                                ),
                              ),
                            if (groups.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(query.isEmpty
                                    ? 'لا توجد أقسام متاحة'
                                    : 'لا توجد أقسام مطابقة'),
                              ),
                            for (final group in groups.entries) ...[
                              if (group.key.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsetsDirectional.fromSTEB(
                                      16, 12, 16, 4),
                                  child: Text(group.key,
                                      style: Theme.of(sheetContext)
                                          .textTheme
                                          .titleSmall),
                                ),
                              for (final option in group.value)
                                ListTile(
                                  title: Text(option.value),
                                  selected: option.key == field.value,
                                  selectedTileColor: WhizzColors.primary
                                      .withValues(alpha: 0.14),
                                  selectedColor: WhizzColors.secondary,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                  trailing: option.key == field.value
                                      ? const Icon(Icons.check_circle_outline)
                                      : null,
                                  onTap: () =>
                                      Navigator.pop(sheetContext, option.key),
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  );
                  if (!field.mounted) return;
                  if (selected == true) {
                    onCreate?.call();
                  } else if (selected is String) {
                    field.didChange(selected);
                    onChanged?.call(selected);
                  }
                },
          child: InputDecorator(
            isEmpty: field.value == null,
            decoration: InputDecoration(
              labelText: label,
              errorText: field.errorText,
              helperText: helperText,
              helperMaxLines: 2,
              enabled: onChanged != null,
              suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
            child: Text(options[field.value] ?? '',
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
}
