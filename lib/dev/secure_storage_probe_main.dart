import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// Temporary technical proof. This entry point uses fictional data only.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SecureStorageProbeApp());
}

class SecureStorageProbeApp extends StatelessWidget {
  const SecureStorageProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Güvenli Saklama Deneyi',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: const SecureStorageProbePage(),
    );
  }
}

class SecureStorageProbePage extends StatefulWidget {
  const SecureStorageProbePage({super.key});

  @override
  State<SecureStorageProbePage> createState() => _SecureStorageProbePageState();
}

class _SecureStorageProbePageState extends State<SecureStorageProbePage> {
  static const _probeKey = 'probe_value';
  static const _probeValue = 'deneme-degeri-01';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: false,
      storageNamespace: 'bitirme_secure_probe_v1',
    ),
  );

  bool _busy = false;
  String _status = 'Henüz okunmadı.';

  // Await each operation and its verification before reporting success.
  Future<String> _writeAndVerify() async {
    await _storage.write(key: _probeKey, value: _probeValue);
    final value = await _storage.read(key: _probeKey);
    if (value != _probeValue) {
      throw StateError('Yazma sonrası okuma eşleşmedi; sonuç doğrulanamadı.');
    }
    return 'Yazıldı ve doğrulandı: $_probeValue';
  }

  Future<String> _read() async {
    final value = await _storage.read(key: _probeKey);
    if (value == null) {
      return 'Kayıt bulunamadı.';
    }
    if (value != _probeValue) {
      throw StateError('Beklenmeyen deneme değeri; sonuç doğrulanamadı.');
    }
    return 'Okundu: $_probeValue';
  }

  Future<String> _deleteAndVerify() async {
    await _storage.delete(key: _probeKey);
    if (await _storage.read(key: _probeKey) != null) {
      throw StateError('Silme doğrulanamadı; kayıt hâlâ okunuyor.');
    }
    return 'Silindi; kayıt bulunamadı.';
  }

  Future<void> _run(Future<String> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'İşlem sürüyor...';
    });

    String result;
    try {
      result = await operation();
    } on PlatformException catch (error) {
      // Display only an error code, never raw platform messages or stack traces.
      result = 'Depolama hatası: ${error.code}. Sonuç doğrulanamadı.';
    } on StateError catch (error) {
      result = error.message.toString();
    } catch (_) {
      result = 'Beklenmeyen depo hatası; sonuç doğrulanamadı.';
    }

    if (!mounted) return;
    setState(() {
      _status = result;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Güvenli Saklama Deneyi')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Kurgusal test değeri: deneme-degeri-01'),
              const SizedBox(height: 12),
              const Text(
                'Yazdıktan sonra uygulamayı tamamen durdurup simgesinden '
                'yeniden açın. Yeniden yazmadan Oku düğmesine basın.',
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : () => _run(_writeAndVerify),
                child: const Text('Yaz ve doğrula'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy ? null : () => _run(_read),
                child: const Text('Oku'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy ? null : () => _run(_deleteAndVerify),
                child: const Text('Sil ve doğrula'),
              ),
              const SizedBox(height: 20),
              if (_busy) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(_status, key: const ValueKey('storage-status')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
