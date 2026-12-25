import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'api.dart';

class ServerSettings extends StatefulWidget {
  const ServerSettings({super.key});
  @override
  State<ServerSettings> createState() => _ServerSettingsState();
}

class _ServerSettingsState extends State<ServerSettings> {
  final _url = TextEditingController(text: Config.baseUrl);
  String? _status;
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  /// Tests the typed address; saves it only when [save] is true.
  Future<void> _run({required bool save}) async {
    final url = Config.normalize(_url.text);
    if (url == null) {
      setState(() => _status = 'Enter an address like http://localhost:6789');
      return;
    }
    if (save) {
      await Config.save(url);
      if (mounted) setState(() => _status = 'Saved');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    String result;
    try {
      // Plain request: the login token is not sent to an untested server.
      final res = await http
          .get(Uri.parse('$url/health'))
          .timeout(Config.httpTimeout);
      result = res.statusCode == 200
          ? 'Connected: ${_summary(res.body)}'
          : 'Server returned HTTP ${res.statusCode}';
    } catch (e) {
      result = 'Could not connect: $e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _status = result;
      });
    }
  }

  String _summary(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return json.entries.map((e) => '${e.key} ${e.value}').join(', ');
    } catch (_) {
      return body;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'Server URL',
            hintText: 'http://localhost:6789',
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _busy ? null : () => _run(save: false),
              child: Text(_busy ? 'Testing…' : 'Test Connection'),
            ),
            TextButton(
              onPressed: () => _run(save: true),
              child: const Text('Save'),
            ),
          ],
        ),
        if (_status != null)
          Text(_status!, style: const TextStyle(color: Colors.white70)),
      ],
    );
  }
}
