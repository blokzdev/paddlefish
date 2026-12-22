import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Options for the thing the user just touched. Resolves to the chosen value.
Future<T?> showChoices<T>(
  BuildContext context, {
  String? title,
  Widget? header,
  required List<SheetChoice<T>> choices,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: Gap.l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
              child: Text(title, style: context.text.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ?header,
          for (final c in choices)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              leading: Icon(c.icon, color: c.danger ? context.colors.error : null),
              title: Text(c.label, style: c.danger ? TextStyle(color: context.colors.error) : null),
              subtitle: c.detail == null ? null : Text(c.detail!),
              onTap: () => Navigator.pop(context, c.value),
            ),
        ],
      ),
    ),
  ),
);

class SheetChoice<T> {
  const SheetChoice(this.value, this.icon, this.label, {this.detail, this.danger = false});
  final T value;
  final IconData icon;
  final String label;
  final String? detail;
  final bool danger;
}

/// A row of two to four options where exactly one is on.
class Segments<T> extends StatelessWidget {
  const Segments({super.key, required this.options, required this.value, required this.onChanged});
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(Gap.xs),
    decoration: BoxDecoration(
      color: context.colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(Corner.m + Gap.xs),
    ),
    child: Row(
      children: [
        for (final MapEntry(:key, value: label) in options.entries)
          Expanded(
            child: Semantics(
              button: true,
              selected: key == value,
              inMutuallyExclusiveGroup: true,
              child: Material(
                color: key == value ? context.palette.raised : Colors.transparent,
                elevation: key == value ? 1 : 0,
                borderRadius: BorderRadius.circular(Corner.m),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onChanged(key),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Center(
                      child: Text(
                        label,
                        style: context.text.labelLarge!.copyWith(
                          color: key == value ? context.colors.primary : context.palette.quiet,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
