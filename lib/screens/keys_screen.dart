import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_provider.dart';
import '../services/key_ring.dart';
import '../services/model_registry.dart';
import '../services/usage.dart';

Future<void> openKeys(
  BuildContext context,
  ApiProvider provider,
  SharedPreferences prefs,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => KeysScreen(provider: provider, prefs: prefs),
  ),
);

class KeysScreen extends StatefulWidget {
  final ApiProvider provider;
  final SharedPreferences prefs;
  const KeysScreen({super.key, required this.provider, required this.prefs});
  @override
  State<KeysScreen> createState() => _KeysScreenState();
}

class _KeysScreenState extends State<KeysScreen> {
  KeyRing get ring => KeyRing.of(widget.provider);
  ModelRegistry get registry => ModelRegistry.forProvider(widget.provider);
  bool monthly = false;
  bool busy = false;
  DateTime date = DateTime.now().toUtc();

  void redraw() => setState(() {});
  @override
  void initState() {
    super.initState();
    Usage.updates.addListener(redraw);
    registry.addListener(redraw);
  }

  @override
  void dispose() {
    Usage.updates.removeListener(redraw);
    registry.removeListener(redraw);
    super.dispose();
  }

  Future<void> change(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      await registry.refresh(force: true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save key settings.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final form = GlobalKey<FormState>();
    String label = '', secret = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add ${widget.provider.label} key'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  autofocus: true,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: 'Nickname',
                    hintText: 'Personal',
                  ),
                  onSaved: (v) => label = v!.trim(),
                  validator: (v) {
                    final name = v?.trim() ?? '';
                    if (name.isEmpty ||
                        name.startsWith('mp_') ||
                        name.startsWith('nvapi-') ||
                        name.startsWith('inferway_')) {
                      return 'Enter a nickname';
                    }
                    if (ring.keys.any(
                      (k) => k.label.toLowerCase() == name.toLowerCase(),
                    )) {
                      return 'Choose another nickname';
                    }
                    return null;
                  },
                ),
                TextFormField(
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'API key'),
                  onSaved: (v) => secret = v!.trim(),
                  validator: (v) {
                    final value = v?.trim() ?? '';
                    if (!ring.accepts(value)) {
                      return 'Enter a valid ${widget.provider.label} key';
                    }
                    if (ring.keys.any((k) => k.secret == value)) {
                      return 'Key already added';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              if (secret == label) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Add and use'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await change(() => ring.add(label, secret));
  }

  Future<void> remove(ApiAccount key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${key.label}?'),
        content: const Text(
          'This removes the key from this device. Pending images may need this key to finish.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await change(() => ring.remove(key));
  }

  void move(int direction) => setState(() {
    date = monthly
        ? DateTime.utc(date.year, date.month + direction)
        : DateTime.utc(date.year, date.month, date.day + direction);
  });

  @override
  Widget build(BuildContext context) {
    final p = widget.provider;
    final selected = ring.current;
    final meter = selected == null ? null : Usage(widget.prefs, p, selected.id);
    final period = usageDay(date).substring(0, monthly ? 7 : 10);
    final rows = meter?.period(period) ?? <String, Totals>{};
    final last = meter == null ? null : widget.prefs.getString(meter.limitKey);
    final now = DateTime.now().toUtc();
    final heading = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: Text('${p.label} keys & usage')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Active key', style: heading),
          const Text(
            'Applies immediately to new requests in all chats with this provider.',
          ),
          for (final key in ring.keys)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                selected == key
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              title: Text(key.label),
              selected: selected == key,
              subtitle: key.environment ? Text(p.environmentVariable) : null,
              onTap: busy || key == selected
                  ? null
                  : () => change(() => ring.select(key)),
              trailing: key.environment
                  ? null
                  : IconButton(
                      tooltip: 'Remove key',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: busy ? null : () => remove(key),
                    ),
            ),
          if (ring.unavailable)
            const Text(
              'Secure storage unavailable. Unlock the device and reopen the app.',
            ),
          OutlinedButton.icon(
            onPressed: busy || ring.unavailable ? null : add,
            icon: const Icon(Icons.add),
            label: const Text('Add API key'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (registry.error != null)
            Text(
              registry.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (p == ApiProvider.malibu)
            const Text(
              'Eligible Malibu accounts share 1M free input and output tokens '
              'per day across supported community models. Resets at 00:00 UTC. '
              'Availability depends on live slots. Other models and usage '
              'beyond the allowance may cost money. Usage below covers only '
              'this key on this device.',
            ),
          if (p == ApiProvider.inferway)
            const Text(
              'Daily free quotas are shared across keys on one account and reset at 00:00 UTC. Registered free accounts can use up to 2M token-equivalents per day on Qwen4 35B A3B Uncensored. Reported tokens are not quota equivalents. Image 2.1 may allow up to 5 free images per day when funds or budget cannot cover an order. Monthly spend limits are separate.',
            ),
          if (last != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('Last provider report\n$last'),
              ),
            ),
          const Divider(height: 32),
          if (selected == null)
            const Text('Select or add a key to see usage.')
          else ...[
            Text('Usage on this device · ${selected.label}', style: heading),
            const Text(
              'UTC · Recorded since tracking began. Tokens include input and output. Paid rates show list prices. Actual charges and allowances depend on the account.',
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Daily')),
                ButtonSegment(value: true, label: Text('Monthly')),
              ],
              selected: {monthly},
              onSelectionChanged: (s) => setState(() {
                monthly = s.first;
                date = now;
              }),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: () => move(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                TextButton(
                  onPressed: () => setState(() => date = now),
                  child: Text(
                    DateFormat(
                      monthly ? 'MMMM yyyy' : 'd MMM yyyy',
                    ).format(date),
                  ),
                ),
                IconButton(
                  onPressed: usageDay(now).startsWith(period)
                      ? null
                      : () => move(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (rows.isEmpty)
              const Text('No replies or images recorded for this period.'),
            for (final row in rows.entries)
              Card(
                child: ListTile(
                  title: Text(row.key),
                  subtitle: Text(
                    '${row.value.description}\n${priceLabel(p, registry.resolve(row.key))}',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
