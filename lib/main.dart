import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'data.dart';

const channel = MethodChannel('nova/device');
const teal = Color(0xff00786b);
const colors = [teal, Color(0xff4964ca), Color(0xffcb3e51), Color(0xffbb6913)];
const icons = [
  Icons.call_received,
  Icons.call_made,
  Icons.call_missed,
  Icons.phone_disabled_outlined,
];
String duration(int n) => '${n ~/ 60}m ${n % 60}s';
String stamp(BuildContext c, int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${MaterialLocalizations.of(c).formatMediumDate(t)} · ${TimeOfDay.fromDateTime(t).format(c)}';
}

void main() => runApp(
  MaterialApp(
    title: 'NovaCall',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: teal,
      scaffoldBackgroundColor: const Color(0xfff5f7fa),
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xfff5f7fa)),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    home: const Journal(),
  ),
);

class Journal extends StatefulWidget {
  const Journal({super.key});
  @override
  State<Journal> createState() => _JournalState();
}

class _JournalState extends State<Journal> {
  List<RowData> rows = [];
  File? file;
  bool busy = false;
  int tab = 0, filter = -1, days = 0;
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void toast(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(s)));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } on PlatformException catch (e) {
      toast(e.message ?? 'Unavailable');
    } on FileSystemException {
      toast('Storage unavailable. Check free space and retry.');
    } catch (_) {
      toast('Could not complete action. Check file and password.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => run(() async {
    final f = File('${await channel.invokeMethod("dir")}/journal.json');
    final data = await f.exists() ? parse(await f.readAsString()) : <RowData>[];
    file = f;
    rows = data;
  });
  Future<void> write(List<RowData> next) async {
    final data = jsonEncode(next);
    if (utf8.encode(data).length > 5900000) {
      toast('Journal full. Export and clear old entries first.');
      return;
    }
    final tmp = File('${file!.path}.tmp');
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(file!.path);
    rows = next;
  }

  Future<bool> confirm(String title, String text, String label) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(label),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> import() async {
    if (await confirm(
      'Import recent calls?',
      'NovaCall needs call history access to copy up to 1,000 recent calls, including names, numbers, dates and durations, into its private journal. No uploads. Edits stay inside NovaCall. You can revoke access in Android settings.',
      'Continue',
    )) {
      await run(() async {
        final history = await channel.invokeListMethod('import');
        if (history == null) return;
        final n = rows.length;
        await write(mergeHistory(rows, history));
        toast('${rows.length - n} new calls imported');
      });
    }
  }

  Future<void> backup(bool save) async {
    final password = await showDialog<String>(
      context: context,
      builder: (c) {
        String p = '', again = '';
        return StatefulBuilder(
          builder: (c, refresh) => AlertDialog(
            title: Text(save ? 'Encrypt backup' : 'Unlock backup'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    save
                        ? 'Includes Trash. Keep this password safe. It cannot be recovered.'
                        : 'Choose your .nova file after entering its password.',
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    obscureText: true,
                    onChanged: (v) => refresh(() => p = v),
                    decoration: const InputDecoration(
                      labelText: 'Password (10+ characters)',
                    ),
                  ),
                  if (save)
                    TextField(
                      obscureText: true,
                      onChanged: (v) => refresh(() => again = v),
                      decoration: const InputDecoration(
                        labelText: 'Repeat password',
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: p.trim().length >= 10 && (!save || p == again)
                    ? () => Navigator.pop(c, p)
                    : null,
                child: const Text('Choose file'),
              ),
            ],
          ),
        );
      },
    );
    if (password == null) return;
    await run(() async {
      if (save) {
        final data = jsonEncode(rows);
        final encrypted = await compute(seal, [data, password]);
        if (await channel.invokeMethod('save', encrypted) == true) {
          toast('Encrypted backup saved');
        }
      } else {
        final data = await channel.invokeMethod<String>('open');
        if (data == null) return;
        final restored = parse(await compute(unseal, [data, password]));
        if (mounted &&
            await confirm(
              'Replace journal?',
              'Replace all ${rows.length} current entries with ${restored.length} backup entries, including Trash? This cannot be undone.',
              'Replace',
            )) {
          await write(restored);
          if (rows == restored) toast('Journal restored');
        }
      }
    });
  }

  void update(RowData r) =>
      run(() => write([r, ...rows.where((v) => v['id'] != r['id'])]));
  Future<void> edit([RowData? r]) async {
    final res = await Navigator.push<RowData>(
      context,
      MaterialPageRoute(builder: (_) => Editor(r)),
    );
    if (res != null) update(res);
  }

  void dial(String phone) => run(() async {
    final n = digits(phone);
    if (n.length < 3 || n.length > 20 || RegExp('[*#;,]').hasMatch(phone)) {
      toast('Enter a valid phone number');
      return;
    }
    if (await channel.invokeMethod('dial', phone.startsWith('+') ? '+$n' : n) !=
        true) {
      toast('Dialer unavailable');
    }
  });
  @override
  Widget build(BuildContext context) {
    final q = search.text.trim().toLowerCase();
    final cutoff = days == 0
        ? 0
        : DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    final list =
        rows
            .where(
              (r) =>
                  r['trash'] == (tab == 3) &&
                  r['date'] >= cutoff &&
                  (tab != 1 || r['star']) &&
                  (filter < 0 || filter == r['kind']) &&
                  ('${r["name"]} ${r["phone"]} ${r["note"]}'
                          .toLowerCase()
                          .contains(q) ||
                      (digits(q).isNotEmpty &&
                          digits(r['phone']).contains(digits(q)))),
            )
            .toList()
          ..sort((a, b) => b['date'].compareTo(a['date']));
    final seconds = list.fold<int>(0, (n, r) => n + (r['seconds'] as int));
    final counts = List.generate(
      4,
      (i) => list.where((r) => r['kind'] == i).length,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.graphic_eq_rounded, color: teal),
            SizedBox(width: 8),
            Text('NovaCall', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          if (Platform.isAndroid)
            IconButton(
              tooltip: 'Import call history',
              onPressed: busy || file == null ? null : import,
              icon: const Icon(Icons.download_rounded),
            ),
          PopupMenuButton<int>(
            enabled: !busy && file != null,
            onSelected: (v) async {
              if (v != 2) {
                await backup(v == 0);
                return;
              }
              if (await confirm(
                    'Open phone history?',
                    'Allow NovaCall to read up to 1,000 recent calls on this phone. Changes here affect the original Phone history. Write permission is requested when you confirm an edit. No uploads.',
                    'Continue',
                  ) &&
                  context.mounted) {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PhoneHistory()),
                );
              }
            },
            itemBuilder: (_) => [
              if (Platform.isAndroid)
                const PopupMenuItem(value: 2, child: Text('Phone history')),
              PopupMenuItem(value: 0, child: Text('Encrypted backup')),
              PopupMenuItem(value: 1, child: Text('Restore backup')),
            ],
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() {
          tab = v;
          search.clear();
          filter = -1;
          days = 0;
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.history), label: 'Journal'),
          NavigationDestination(
            icon: Icon(Icons.star_outline),
            label: 'Starred',
          ),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Insights'),
          NavigationDestination(
            icon: Icon(Icons.delete_outline),
            label: 'Trash',
          ),
        ],
      ),
      floatingActionButton: tab == 0 && file != null && !busy
          ? FloatingActionButton.extended(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Log call'),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                if (busy) const LinearProgressIndicator(),
                if (file == null && !busy)
                  FilledButton(
                    onPressed: load,
                    child: const Text('Retry loading journal'),
                  ),
                if (file != null)
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                        itemCount: tab == 2 ? 2 : list.length + 2,
                        itemBuilder: (c, i) {
                          if (i == 0) {
                            return Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(24),
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xff102d43),
                                        Color(0xff00675f),
                                      ],
                                    ),
                                  ),
                                  child: DefaultTextStyle(
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                [
                                                  'Call journal',
                                                  'Starred calls',
                                                  'Call insights',
                                                  'Trash',
                                                ][tab],
                                                style: const TextStyle(
                                                  fontSize: 20,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                            DropdownButton<int>(
                                              value: days,
                                              dropdownColor: teal,
                                              iconEnabledColor: Colors.white,
                                              style: const TextStyle(
                                                color: Colors.white,
                                              ),
                                              underline: const SizedBox(),
                                              items: [
                                                for (final d in [0, 7, 30, 90])
                                                  DropdownMenuItem(
                                                    value: d,
                                                    child: Text(
                                                      d == 0
                                                          ? 'All time'
                                                          : '$d days',
                                                    ),
                                                  ),
                                              ],
                                              onChanged: (v) =>
                                                  setState(() => days = v!),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          duration(seconds),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 30,
                                            color: Color(0xff8af5d0),
                                          ),
                                        ),
                                        Text(
                                          '${list.length} calls   •   ${counts[2]} missed',
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextField(
                                  controller: search,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(Icons.search),
                                    hintText: 'Name, number or note',
                                    suffixIcon: q.isEmpty
                                        ? null
                                        : IconButton(
                                            onPressed: () =>
                                                setState(search.clear),
                                            icon: const Icon(Icons.close),
                                          ),
                                  ),
                                ),
                                if (tab != 2)
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (int k = -1; k < 4; k++)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 8,
                                              top: 6,
                                              bottom: 6,
                                            ),
                                            child: ChoiceChip(
                                              label: Text(
                                                k < 0 ? 'All' : kinds[k],
                                              ),
                                              selected: filter == k,
                                              onSelected: (_) =>
                                                  setState(() => filter = k),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            );
                          }
                          if (i == 1) {
                            if (list.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 36,
                                ),
                                child: Column(
                                  children: [
                                    const Icon(
                                      Icons.phone_in_talk_outlined,
                                      size: 44,
                                      color: teal,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      rows.isEmpty && tab == 0
                                          ? 'Start your private call journal'
                                          : 'No matching calls',
                                      style: Theme.of(c).textTheme.titleMedium,
                                    ),
                                    if (tab == 0 && rows.isEmpty) ...[
                                      const Text(
                                        'Tap Log call to add a conversation.',
                                      ),
                                      if (Platform.isAndroid)
                                        OutlinedButton(
                                          onPressed: import,
                                          child: const Text(
                                            'Import recent calls',
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                              );
                            }
                            if (tab != 2) return const SizedBox();
                            final totals = <String, int>{};
                            for (final r in list) {
                              final name = r['name'] == ''
                                  ? r['phone']
                                  : r['name'];
                              totals[name] = (totals[name] ?? 0) + 1;
                            }
                            final top = totals.entries.toList()
                              ..sort((a, b) => b.value.compareTo(a.value));
                            return Column(
                              children: [
                                for (int k = 0; k < 4; k++)
                                  ListTile(
                                    leading: Icon(icons[k], color: colors[k]),
                                    title: Text(kinds[k]),
                                    subtitle: LinearProgressIndicator(
                                      value: counts[k] / list.length,
                                      color: colors[k],
                                    ),
                                    trailing: Text('${counts[k]}'),
                                  ),
                                const Divider(),
                                const ListTile(
                                  title: Text('Most frequent callers'),
                                ),
                                for (final e in top.take(5))
                                  ListTile(
                                    title: Text(
                                      e.key.isEmpty ? 'Unknown' : e.key,
                                    ),
                                    trailing: Text('${e.value} calls'),
                                  ),
                              ],
                            );
                          }
                          final r = list[i - 2];
                          final int k = r['kind'];
                          return Card(
                            color: Colors.white,
                            elevation: 0,
                            child: Column(
                              children: [
                                ListTile(
                                  onTap: tab == 3 ? null : () => edit(r),
                                  leading: CircleAvatar(
                                    backgroundColor: colors[k].withAlpha(22),
                                    child: Icon(icons[k], color: colors[k]),
                                  ),
                                  title: Text(
                                    r['name'] != ''
                                        ? r['name']
                                        : r['phone'] == ''
                                        ? 'Unknown'
                                        : r['phone'],
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${r["name"] == "" ? "" : r["phone"] + "\n"}${stamp(c, r["date"])}\n${kinds[k]} · ${duration(r["seconds"])}',
                                  ),
                                  trailing: tab == 3
                                      ? null
                                      : IconButton(
                                          tooltip: 'Star',
                                          onPressed: () => update({
                                            ...r,
                                            'star': !r['star'],
                                          }),
                                          icon: Icon(
                                            r['star']
                                                ? Icons.star
                                                : Icons.star_border,
                                            color: const Color(0xffcc8100),
                                          ),
                                        ),
                                ),
                                if (r['note'] != '')
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        r['note'],
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: tab == 3
                                      ? [
                                          TextButton(
                                            onPressed: () =>
                                                update({...r, 'trash': false}),
                                            child: const Text('Restore'),
                                          ),
                                          IconButton(
                                            tooltip: 'Delete forever',
                                            onPressed: () async {
                                              if (await confirm(
                                                'Delete permanently?',
                                                'This removes the journal entry from NovaCall.',
                                                'Delete',
                                              )) {
                                                run(
                                                  () => write(
                                                    rows
                                                        .where((v) => v != r)
                                                        .toList(),
                                                  ),
                                                );
                                              }
                                            },
                                            icon: const Icon(
                                              Icons.delete_forever,
                                            ),
                                          ),
                                        ]
                                      : [
                                          IconButton(
                                            tooltip: 'Open dialer',
                                            onPressed: () => dial(r['phone']),
                                            icon: const Icon(
                                              Icons.call_outlined,
                                              color: teal,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Edit',
                                            onPressed: () => edit(r),
                                            icon: const Icon(
                                              Icons.edit_outlined,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Move to trash',
                                            onPressed: () =>
                                                update({...r, 'trash': true}),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                            ),
                                          ),
                                        ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String> seal(List<String> a) => vault(a.first, a.last, true);
Future<String> unseal(List<String> a) => vault(a.first, a.last, false);

class Editor extends StatefulWidget {
  final RowData? row;
  final bool device;
  const Editor(this.row, {super.key, this.device = false});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  late final RowData r = {
    ...(widget.row ??
        {
          'id': 'manual-${DateTime.now().microsecondsSinceEpoch}',
          'phone': '',
          'name': '',
          'date': DateTime.now().millisecondsSinceEpoch,
          'seconds': 0,
          'kind': 1,
          'note': '',
          'star': false,
          'trash': false,
        }),
  };
  final key = GlobalKey<FormState>();
  @override
  Widget build(BuildContext context) {
    final t = DateTime.fromMillisecondsSinceEpoch(r['date']);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.row == null ? 'Log call' : 'Edit entry'),
      ),
      body: SafeArea(
        child: Form(
          key: key,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                widget.device
                    ? 'Original phone history • Review before saving'
                    : 'Changes apply only to your NovaCall journal.',
              ),
              const SizedBox(height: 18),
              TextFormField(
                enabled: !widget.device,
                initialValue: r['name'],
                decoration: const InputDecoration(labelText: 'Name'),
                onChanged: (s) => r['name'] = s.trim(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: r['phone'],
                decoration: const InputDecoration(labelText: 'Phone number'),
                keyboardType: TextInputType.phone,
                onChanged: (s) => r['phone'] = s.trim(),
                validator: (s) =>
                    widget.device &&
                        s!.trim() != widget.row!['phone'] &&
                        !RegExp(r'^\+?[0-9]{3,20}$').hasMatch(s.trim())
                    ? 'Use 3–20 digits with optional +'
                    : s!.trim().isEmpty && widget.row == null
                    ? 'Enter a number'
                    : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: r['kind'],
                items: [
                  for (int i = 0; i < 4; i++)
                    DropdownMenuItem(value: i, child: Text(kinds[i])),
                ],
                onChanged: (i) => r['kind'] = i,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(stamp(context, r['date'])),
                trailing: const Icon(Icons.edit_calendar),
                onTap: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: t,
                    firstDate: DateTime(1969),
                    lastDate: DateTime(9999, 12, 31),
                  );
                  if (d == null || !context.mounted) return;
                  final time = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay.fromDateTime(t),
                  );
                  if (time != null && mounted) {
                    setState(
                      () => r['date'] = DateTime(
                        d.year,
                        d.month,
                        d.day,
                        time.hour,
                        time.minute,
                      ).millisecondsSinceEpoch,
                    );
                  }
                },
              ),
              TextFormField(
                initialValue: r['seconds'].toString(),
                decoration: const InputDecoration(
                  labelText: 'Duration in seconds',
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(8),
                ],
                onChanged: (s) => r['seconds'] = int.tryParse(s) ?? 0,
              ),
              const SizedBox(height: 12),
              if (!widget.device)
                TextFormField(
                  initialValue: r['note'],
                  decoration: const InputDecoration(
                    labelText: 'Notes',
                    alignLabelWithHint: true,
                  ),
                  maxLines: 5,
                  maxLength: 2000,
                  onChanged: (s) => r['note'] = s.trim(),
                ),
              if (!widget.device)
                SwitchListTile(
                  title: const Text('Starred'),
                  value: r['star'],
                  onChanged: (s) => setState(() => r['star'] = s),
                ),
              FilledButton.icon(
                onPressed: () {
                  if (key.currentState!.validate() && r['date'] >= 0) {
                    Navigator.pop(context, r);
                  } else if (r['date'] < 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Choose a date after 1970')),
                    );
                  }
                },
                icon: const Icon(Icons.check),
                label: Text(widget.device ? 'Review changes' : 'Save entry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PhoneHistory extends StatefulWidget {
  const PhoneHistory({super.key});
  @override
  State<PhoneHistory> createState() => _PhoneHistoryState();
}

class _PhoneHistoryState extends State<PhoneHistory> {
  List<dynamic> calls = [];
  bool loading = true;
  String message = '';
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() {
      loading = true;
      message = '';
      calls = [];
    });
    try {
      calls = await channel.invokeListMethod('import') ?? [];
    } on PlatformException catch (e) {
      message = e.message ?? 'Access unavailable';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String describe(RowData r) =>
      "${r['phone']}\n${kinds[r['kind']]} · ${r['seconds']} seconds\n${DateTime.fromMillisecondsSinceEpoch(r['date'])}";
  Future<void> edit(List<dynamic> item) async {
    final before = <String, dynamic>{
      'phone': item[0],
      'name': item[1],
      'date': item[2],
      'seconds': item[3],
      'kind': item[4],
    };
    final after = await Navigator.push<RowData>(
      context,
      MaterialPageRoute(builder: (_) => Editor(before, device: true)),
    );
    if (!mounted || after == null || describe(before) == describe(after)) {
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Change original call?'),
        content: SingleChildScrollView(
          child: Text(
            'Before\n${describe(before)}\n\nAfter\n${describe(after)}\n\nThis changes the Phone app record. Journal backups cannot undo this edit.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Update phone'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    setState(() => loading = true);
    var status = 'Could not verify the change';
    try {
      final ok = await channel.invokeMethod('applyEdit', [
        item,
        [after['phone'], after['date'], after['seconds'], after['kind']],
      ]);
      if (ok == true) status = 'Original call updated and verified';
    } on PlatformException catch (e) {
      status = e.message ?? status;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(status)));
    await refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Phone history'),
      actions: [
        IconButton(
          onPressed: loading ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : calls.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(message.isEmpty ? 'No recent calls' : message),
              ),
            )
          : ListView.builder(
              itemCount: calls.length + 1,
              itemBuilder: (c, i) {
                if (i == 0) {
                  return const ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('Original device records'),
                    subtitle: Text(
                      'Tap a call to review an edit. Journal copies stay separate.',
                    ),
                  );
                }
                final r = calls[i - 1] as List;
                final canEdit = r[6] == 1 && r[0].toString().isNotEmpty;
                return ListTile(
                  leading: Icon(icons[r[4]], color: colors[r[4]]),
                  title: Text(canEdit ? r[0] : 'Private / unavailable'),
                  subtitle: Text(
                    '${stamp(c, r[2])}\n${kinds[r[4]]} · ${duration(r[3])}',
                  ),
                  trailing: Icon(
                    canEdit ? Icons.edit_outlined : Icons.lock_outline,
                  ),
                  onTap: canEdit ? () => edit(r) : null,
                );
              },
            ),
    ),
  );
}
