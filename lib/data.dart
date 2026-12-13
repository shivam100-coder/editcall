import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';

typedef RowData = Map<String, dynamic>;
const kinds = ['Incoming', 'Outgoing', 'Missed', 'Rejected'];
String digits(String n) => n.replaceAll(RegExp('[^0-9]'), '');
List<RowData> parse(String data) {
  final all = (jsonDecode(data) as List).cast<RowData>().toList();
  final keys = <String>{};
  for (final r in all) {
    if (!keys.add(r['id'] as String) ||
        r['star'] is! bool ||
        r['trash'] is! bool ||
        r['kind'] is! int ||
        r['kind'] < 0 ||
        r['kind'] > 3 ||
        r['date'] is! int ||
        r['date'] < 0 ||
        r['date'] > 253402214400000 ||
        r['seconds'] is! int ||
        r['seconds'] < 0 ||
        ['name', 'phone', 'note'].any((k) => r[k] is! String)) {
      throw const FormatException();
    }
  }
  return all;
}

List<RowData> mergeHistory(List<RowData> old, List<dynamic> history) {
  final ids = old.map((r) => r['id']).toSet();
  final out = [...old];
  for (final item in history) {
    final id = 'device-${item[2]}-${digits(item[0])}-${item[4]}';
    if (ids.add(id)) {
      out.add({
        'id': id,
        'phone': item[0],
        'name': item[1],
        'date': item[2],
        'seconds': item[3],
        'kind': item[4],
        'note': '',
        'star': false,
        'trash': false,
      });
    }
  }
  return out;
}

Future<String> vault(String content, String password, bool save) async {
  final aes = AesGcm.with256bits();
  final random = Random.secure();
  final bytes = save
      ? List.generate(16, (_) => random.nextInt(256))
      : base64Decode(content);
  final salt = bytes.sublist(0, 16);
  final key = await Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt);
  if (save) {
    final box = await aes.encrypt(utf8.encode(content), secretKey: key);
    return base64Encode([...salt, ...box.concatenation()]);
  }
  return utf8.decode(
    await aes.decrypt(
      SecretBox.fromConcatenation(
        bytes.sublist(16),
        nonceLength: 12,
        macLength: 16,
      ),
      secretKey: key,
    ),
  );
}
