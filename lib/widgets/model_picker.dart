import 'package:flutter/material.dart';

import '../services/api_provider.dart';
import '../services/model_catalog.dart';
import '../services/usage.dart';
import '../services/model_registry.dart';

/// True if [m] matches every whitespace separated term of [query]
/// (id, name, publisher, plus the keywords "vision" / "image").
bool modelMatchesQuery(ModelInfo m, String query, {bool community = false}) {
  final terms = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty);
  if (terms.isEmpty) return true;
  final hay =
      '${m.id} ${m.name} ${m.shortName} ${m.ownedBy}'
              '${m.supportsVision ? ' vision' : ''}${m.isImageGen ? ' image' : ''}'
          .toLowerCase();
  return terms.every(
    (term) => term == 'free' && community
        ? ModelCatalog.malibuCommunity.contains(m.id)
        : hay.contains(term),
  );
}

class _ModelBadge extends StatelessWidget {
  final String label;
  const _ModelBadge(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.purple.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          color: Colors.purple,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Searchable, publisher-grouped model list with a status line and refresh
/// button. Backed by [ModelRegistry] and rebuilt whenever it changes.
///
/// Needs a bounded height (wrap in a SizedBox or Expanded).
class ModelPicker extends StatefulWidget {
  final String selectedId;
  final ValueChanged<String> onSelected;
  final ModelRegistry? registry;

  const ModelPicker({
    super.key,
    required this.selectedId,
    required this.onSelected,
    this.registry,
  });

  @override
  State<ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<ModelPicker> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  ModelRegistry get _registry => widget.registry ?? ModelRegistry.instance;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.5);

    return ListenableBuilder(
      listenable: _registry,
      builder: (context, _) {
        final all = _registry.pickerModels(includeId: widget.selectedId);
        final malibu = _registry.provider == ApiProvider.malibu;
        final shown = all
            .where((m) => modelMatchesQuery(m, _query, community: malibu))
            .toList();

        // Flatten into publisher headers + model rows.
        final rows = <Object>[];
        String? last;
        for (final m in shown) {
          final pub = m.publisher.isNotEmpty ? m.publisher : 'other';
          if (pub != last) {
            rows.add(pub);
            last = pub;
          }
          rows.add(m);
        }

        final error = _registry.error;
        return Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _registry.statusText,
                    key: const Key('model_picker_status'),
                    style: TextStyle(fontSize: 11.5, color: muted),
                  ),
                ),
                SizedBox(
                  width: 36,
                  height: 36,
                  child: _registry.isLoading
                      ? const Padding(
                          padding: EdgeInsets.all(9),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          key: const Key('model_picker_refresh'),
                          tooltip: 'Refresh model list',
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                          onPressed: () => _registry.refresh(force: true),
                        ),
                ),
              ],
            ),
            if (error != null && error.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    error,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ),
            TextField(
              key: const Key('model_picker_search'),
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: malibu
                    ? 'Search models or type "free"'
                    : 'Search ${all.length} models…',
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          _searchCtrl.clear();
                          _query = '';
                        }),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        'No models match "$_query"',
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final row = rows[i];
                        if (row is String) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                            child: Text(
                              row.toUpperCase(),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          );
                        }
                        return _tile(theme, row as ModelInfo);
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _tile(ThemeData theme, ModelInfo m) {
    final selected = m.id == widget.selectedId;
    return GestureDetector(
      key: Key('model_tile_${m.id}'),
      onTap: () => widget.onSelected(m.id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outline.withValues(alpha: 0.35),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        m.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: selected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                      if (m.supportsVision) const _ModelBadge('👁 Vision'),
                      if (m.isImageGen) const _ModelBadge('🎨 Image Gen'),
                    ],
                  ),
                  Text(
                    priceLabel(_registry.provider, m),
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    m.id,
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens [ModelPicker] in a bottom sheet; resolves to the chosen id or null.
Future<String?> showModelPickerSheet(
  BuildContext context, {
  required String selectedId,
  ModelRegistry? registry,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => FractionallySizedBox(
      heightFactor: 0.85,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: ModelPicker(
          selectedId: selectedId,
          registry: registry,
          onSelected: (id) => Navigator.pop(ctx, id),
        ),
      ),
    ),
  );
}

/// Tappable tile showing the current model; opens the picker sheet.
class ModelPickerTile extends StatelessWidget {
  final String modelId;
  final ValueChanged<String> onChanged;
  final ModelRegistry? registry;

  const ModelPickerTile({
    super.key,
    required this.modelId,
    required this.onChanged,
    this.registry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reg = registry ?? ModelRegistry.instance;
    return ListenableBuilder(
      listenable: reg,
      builder: (context, _) {
        final m = reg.resolve(modelId);
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            final id = await showModelPickerSheet(
              context,
              selectedId: modelId,
              registry: reg,
            );
            if (id != null) onChanged(id);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.5),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(m.name, style: const TextStyle(fontSize: 14)),
                          if (m.supportsVision) const _ModelBadge('👁 Vision'),
                          if (m.isImageGen) const _ModelBadge('🎨 Image Gen'),
                        ],
                      ),
                      Text(
                        m.id,
                        style: TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.unfold_more_rounded, size: 20),
              ],
            ),
          ),
        );
      },
    );
  }
}
