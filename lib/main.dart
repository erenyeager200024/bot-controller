import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart' as classic;
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as ble;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
    DeviceOrientation.portraitUp,
  ]);
  runApp(const OmniBotApp());
}

class OmniBotApp extends StatelessWidget {
  const OmniBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OmniBot RC',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0E17),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00F0FF),
          secondary: Color(0xFFFF2A85),
          surface: Color(0xFF131A2A),
        ),
      ),
      home: const CockpitScreen(),
    );
  }
}

enum BtMode { classicSpp, ble }

class CommandConfig {
  String forward;
  String backward;
  String left;
  String right;
  String stop;
  String speed0;
  String speed1;
  String speed2;
  String speed3;
  String speed4;
  String lineEnding;

  CommandConfig({
    this.forward = 'F',
    this.backward = 'B',
    this.left = 'L',
    this.right = 'R',
    this.stop = 'S',
    this.speed0 = '0',
    this.speed1 = '1',
    this.speed2 = '2',
    this.speed3 = '3',
    this.speed4 = '4',
    this.lineEnding = '',
  });

  static Future<CommandConfig> load() async {
    final p = await SharedPreferences.getInstance();
    return CommandConfig(
      forward: p.getString('cmd_f') ?? 'F',
      backward: p.getString('cmd_b') ?? 'B',
      left: p.getString('cmd_l') ?? 'L',
      right: p.getString('cmd_r') ?? 'R',
      stop: p.getString('cmd_s') ?? 'S',
      speed0: p.getString('cmd_0') ?? '0',
      speed1: p.getString('cmd_1') ?? '1',
      speed2: p.getString('cmd_2') ?? '2',
      speed3: p.getString('cmd_3') ?? '3',
      speed4: p.getString('cmd_4') ?? '4',
      lineEnding: p.getString('cmd_end') ?? '',
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('cmd_f', forward);
    await p.setString('cmd_b', backward);
    await p.setString('cmd_l', left);
    await p.setString('cmd_r', right);
    await p.setString('cmd_s', stop);
    await p.setString('cmd_0', speed0);
    await p.setString('cmd_1', speed1);
    await p.setString('cmd_2', speed2);
    await p.setString('cmd_3', speed3);
    await p.setString('cmd_4', speed4);
    await p.setString('cmd_end', lineEnding);
  }
}

class CockpitScreen extends StatefulWidget {
  const CockpitScreen({super.key});

  @override
  State<CockpitScreen> createState() => _CockpitScreenState();
}

class _CockpitScreenState extends State<CockpitScreen> {
  BtMode _mode = BtMode.classicSpp;
  CommandConfig _cmd = CommandConfig();

  // Connection state
  bool _isConnected = false;
  bool _isConnecting = false;
  String _deviceName = 'Disconnected';
  String _activeDir = 'S';
  int _speedPreset = 1; // Default 1/4 speed (25%)
  String _lastTx = '--';
  final List<String> _txLog = [];

  // Classic SPP
  classic.BluetoothConnection? _classicConn;

  // BLE
  ble.BluetoothDevice? _bleDevice;
  ble.BluetoothCharacteristic? _bleWriteChar;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final loaded = await CommandConfig.load();
    setState(() => _cmd = loaded);
    await _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
  }

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }

  Future<void> _disconnect() async {
    try {
      await _classicConn?.close();
    } catch (_) {}
    _classicConn = null;

    try {
      await _bleDevice?.disconnect();
    } catch (_) {}
    _bleDevice = null;
    _bleWriteChar = null;

    if (mounted) {
      setState(() {
        _isConnected = false;
        _isConnecting = false;
        _deviceName = 'Disconnected';
        _activeDir = 'S';
      });
    }
  }

  Future<void> _sendRaw(String payload, {String? label}) async {
    final dataStr = '$payload${_cmd.lineEnding}';
    final bytes = Uint8List.fromList(utf8.encode(dataStr));

    setState(() {
      _lastTx = label ?? payload;
      _txLog.insert(0, '${TimeOfDay.now().format(context)}  TX → $payload');
      if (_txLog.length > 6) _txLog.removeLast();
    });

    if (!_isConnected) return;

    try {
      if (_mode == BtMode.classicSpp && _classicConn != null) {
        _classicConn!.output.add(bytes);
        await _classicConn!.output.allSent;
      } else if (_mode == BtMode.ble && _bleWriteChar != null) {
        final withoutResp = _bleWriteChar!.properties.writeWithoutResponse;
        await _bleWriteChar!.write(bytes, withoutResponse: withoutResp);
      }
    } catch (e) {
      _disconnect();
    }
  }

  void _drive(String dirKey) {
    HapticFeedback.lightImpact();
    setState(() => _activeDir = dirKey);
    switch (dirKey) {
      case 'F':
        _sendRaw(_cmd.forward, label: 'FWD');
        break;
      case 'B':
        _sendRaw(_cmd.backward, label: 'REV');
        break;
      case 'L':
        _sendRaw(_cmd.left, label: 'LEFT');
        break;
      case 'R':
        _sendRaw(_cmd.right, label: 'RIGHT');
        break;
      default:
        _sendRaw(_cmd.stop, label: 'STOP');
    }
  }

  void _setSpeed(int level) {
    HapticFeedback.selectionClick();
    setState(() => _speedPreset = level);
    final cmds = [_cmd.speed0, _cmd.speed1, _cmd.speed2, _cmd.speed3, _cmd.speed4];
    _sendRaw(cmds[level], label: 'SPD $level');
  }

  Future<void> _openScanner() async {
    await _requestPermissions();
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131A2A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _DevicePickerSheet(
        mode: _mode,
        onSelectClassic: (dev) async {
          Navigator.pop(context);
          await _connectClassic(dev);
        },
        onSelectBle: (dev) async {
          Navigator.pop(context);
          await _connectBle(dev);
        },
      ),
    );
  }

  Future<void> _connectClassic(classic.BluetoothDevice dev) async {
    await _disconnect();
    setState(() {
      _isConnecting = true;
      _deviceName = 'Connecting ${dev.name ?? dev.address}...';
    });
    try {
      final conn = await classic.BluetoothConnection.toAddress(dev.address);
      setState(() {
        _classicConn = conn;
        _isConnected = true;
        _isConnecting = false;
        _deviceName = dev.name ?? dev.address;
      });
      conn.input?.listen((_) {}, onDone: _disconnect);
      _setSpeed(_speedPreset);
    } catch (e) {
      _disconnect();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Classic BT connection failed: $e')),
        );
      }
    }
  }

  Future<void> _connectBle(ble.BluetoothDevice dev) async {
    await _disconnect();
    setState(() {
      _isConnecting = true;
      _deviceName = 'Connecting ${dev.platformName}...';
    });
    try {
      await dev.connect(timeout: const Duration(seconds: 10));
      final services = await dev.discoverServices();
      ble.BluetoothCharacteristic? foundChar;

      // Auto-detect writable UART characteristic (Nordic UART, HM-10 FFE1, or any writable)
      for (final s in services) {
        for (final c in s.characteristics) {
          final uuid = c.uuid.toString().toLowerCase();
          if (uuid.contains('ffe1') || uuid.contains('6e400002')) {
            foundChar = c;
            break;
          }
          if (foundChar == null && (c.properties.write || c.properties.writeWithoutResponse)) {
            foundChar = c;
          }
        }
      }

      if (foundChar == null) {
        throw Exception('No writable BLE characteristic found');
      }

      setState(() {
        _bleDevice = dev;
        _bleWriteChar = foundChar;
        _isConnected = true;
        _isConnecting = false;
        _deviceName = dev.platformName.isNotEmpty ? dev.platformName : dev.remoteId.str;
      });
      _setSpeed(_speedPreset);
    } catch (e) {
      _disconnect();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('BLE connection failed: $e')),
        );
      }
    }
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.push<CommandConfig>(
      context,
      MaterialPageRoute(builder: (_) => SettingsScreen(config: _cmd)),
    );
    if (updated != null) {
      setState(() => _cmd = updated);
      await updated.save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final speedPercent = (_speedPreset * 25);
    final pwmValue = (_speedPreset == 0) ? 0 : ((_speedPreset * 255) / 4).round();
    const accent = Color(0xFF00F0FF);
    const pink = Color(0xFFFF2A85);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // --- TOP BAR ---
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF101624),
                border: Border(bottom: BorderSide(color: accent.withOpacity(0.2))),
              ),
              child: Row(
                children: [
                  const Icon(Icons.bolt, color: accent, size: 22),
                  const SizedBox(width: 6),
                  const Text(
                    'OMNIBOT RC',
                    style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.5, fontSize: 15),
                  ),
                  const Spacer(),
                  // Classic / BLE Toggle
                  SegmentedButton<BtMode>(
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: WidgetStateProperty.resolveWith((s) =>
                          s.contains(WidgetState.selected) ? accent.withOpacity(0.25) : Colors.transparent),
                    ),
                    segments: const [
                      ButtonSegment(value: BtMode.classicSpp, label: Text('HC-05', style: TextStyle(fontSize: 11))),
                      ButtonSegment(value: BtMode.ble, label: Text('BLE', style: TextStyle(fontSize: 11))),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) {
                      _disconnect();
                      setState(() => _mode = s.first);
                    },
                  ),
                  const SizedBox(width: 8),
                  // Connect Button
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _isConnected ? const Color(0xFF00E676) : accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: Size.zero,
                    ),
                    onPressed: _isConnected ? _disconnect : _openScanner,
                    icon: Icon(_isConnected ? Icons.bluetooth_connected : Icons.bluetooth, size: 16),
                    label: Text(
                      _isConnecting ? '...' : (_isConnected ? 'LINKED' : 'CONNECT'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.tune, color: Colors.white70, size: 20),
                    onPressed: _openSettings,
                  ),
                ],
              ),
            ),

            // --- STATUS STRIP ---
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isConnected ? const Color(0xFF00E676) : pink,
                      boxShadow: [
                        BoxShadow(
                          color: _isConnected ? const Color(0xFF00E676) : pink,
                          blurRadius: 8,
                        )
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _deviceName,
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    'LAST: $_lastTx',
                    style: const TextStyle(fontSize: 12, color: accent, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),

            // --- MAIN COCKPIT ---
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  // LEFT: Glowing D-Pad
                  Expanded(
                    flex: 5,
                    child: Center(
                      child: SizedBox(
                        width: 220,
                        height: 220,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              top: 0,
                              child: _PadButton(
                                icon: Icons.keyboard_arrow_up,
                                active: _activeDir == 'F',
                                color: accent,
                                onPress: () => _drive('F'),
                                onRelease: () => _drive('S'),
                              ),
                            ),
                            Positioned(
                              bottom: 0,
                              child: _PadButton(
                                icon: Icons.keyboard_arrow_down,
                                active: _activeDir == 'B',
                                color: accent,
                                onPress: () => _drive('B'),
                                onRelease: () => _drive('S'),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              child: _PadButton(
                                icon: Icons.keyboard_arrow_left,
                                active: _activeDir == 'L',
                                color: accent,
                                onPress: () => _drive('L'),
                                onRelease: () => _drive('S'),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              child: _PadButton(
                                icon: Icons.keyboard_arrow_right,
                                active: _activeDir == 'R',
                                color: accent,
                                onPress: () => _drive('R'),
                                onRelease: () => _drive('S'),
                              ),
                            ),
                            _PadButton(
                              icon: Icons.stop_rounded,
                              active: _activeDir == 'S',
                              color: pink,
                              size: 62,
                              onPress: () => _drive('S'),
                              onRelease: () {},
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // RIGHT: PWM Gauge & Speed Slider
                  Expanded(
                    flex: 4,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Glowing Ring Gauge
                        SizedBox(
                          width: 118,
                          height: 118,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CircularProgressIndicator(
                                value: _speedPreset / 4.0,
                                strokeWidth: 10,
                                backgroundColor: Colors.white10,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _speedPreset == 4 ? pink : accent,
                                ),
                              ),
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '$speedPercent%',
                                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
                                  ),
                                  Text(
                                    'PWM $pwmValue',
                                    style: const TextStyle(fontSize: 11, color: Colors.white60),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Slider(
                          value: _speedPreset.toDouble(),
                          min: 0,
                          max: 4,
                          divisions: 4,
                          activeColor: accent,
                          label: '$speedPercent%',
                          onChanged: (v) => _setSpeed(v.round()),
                        ),
                        Wrap(
                          spacing: 6,
                          children: List.generate(5, (i) {
                            final labels = ['0', '1/4', '1/2', '3/4', 'MAX'];
                            final selected = _speedPreset == i;
                            return ChoiceChip(
                              label: Text(labels[i], style: const TextStyle(fontSize: 11)),
                              selected: selected,
                              selectedColor: accent.withOpacity(0.3),
                              onSelected: (_) => _setSpeed(i),
                            );
                          }),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // --- TELEMETRY LOG BAR ---
            Container(
              width: double.infinity,
              height: 54,
              margin: const EdgeInsets.all(10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1422),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
              ),
              child: _txLog.isEmpty
                  ? const Center(
                      child: Text(
                        'Tap CONNECT to link HC-05 (Classic) or ESP32-C3 (BLE)',
                        style: TextStyle(fontSize: 11, color: Colors.white38),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _txLog.length,
                      itemBuilder: (_, i) => Text(
                        _txLog[i],
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: accent),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PadButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final Color color;
  final double size;
  final VoidCallback onPress;
  final VoidCallback onRelease;

  const _PadButton({
    required this.icon,
    required this.active,
    required this.color,
    this.size = 70,
    required this.onPress,
    required this.onRelease,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => onPress(),
      onTapUp: (_) => onRelease(),
      onTapCancel: onRelease,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: active ? color.withOpacity(0.28) : const Color(0xFF151E33),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? color : Colors.white24, width: active ? 2.5 : 1.2),
          boxShadow: active
              ? [BoxShadow(color: color.withOpacity(0.55), blurRadius: 18, spreadRadius: 1)]
              : [],
        ),
        child: Icon(icon, size: size * 0.55, color: active ? color : Colors.white),
      ),
    );
  }
}

class _DevicePickerSheet extends StatefulWidget {
  final BtMode mode;
  final void Function(classic.BluetoothDevice) onSelectClassic;
  final void Function(ble.BluetoothDevice) onSelectBle;

  const _DevicePickerSheet({
    required this.mode,
    required this.onSelectClassic,
    required this.onSelectBle,
  });

  @override
  State<_DevicePickerSheet> createState() => _DevicePickerSheetState();
}

class _DevicePickerSheetState extends State<_DevicePickerSheet> {
  List<classic.BluetoothDevice> _pairedClassic = [];
  List<ble.ScanResult> _bleResults = [];
  bool _loading = true;
  StreamSubscription? _bleSub;

  @override
  void initState() {
    super.initState();
    if (widget.mode == BtMode.classicSpp) {
      _loadClassic();
    } else {
      _scanBle();
    }
  }

  Future<void> _loadClassic() async {
    try {
      final list = await classic.FlutterBluetoothSerial.instance.getBondedDevices();
      if (mounted) setState(() { _pairedClassic = list; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scanBle() async {
    _bleSub = ble.FlutterBluePlus.scanResults.listen((results) {
      if (mounted) {
        setState(() {
          _bleResults = results.where((r) => r.device.platformName.isNotEmpty).toList();
        });
      }
    });
    await ble.FlutterBluePlus.startScan(timeout: const Duration(seconds: 6));
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _bleSub?.cancel();
    ble.FlutterBluePlus.stopScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.mode == BtMode.classicSpp
                ? 'Paired Classic Devices (HC-05 / ESP32)'
                : 'Nearby BLE Devices (ESP32-C3 / HM-10)',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          if (_loading) const CircularProgressIndicator(),
          Flexible(
            child: widget.mode == BtMode.classicSpp
                ? ListView.builder(
                    shrinkWrap: true,
                    itemCount: _pairedClassic.length,
                    itemBuilder: (_, i) {
                      final d = _pairedClassic[i];
                      return ListTile(
                        leading: const Icon(Icons.bluetooth, color: Color(0xFF00F0FF)),
                        title: Text(d.name ?? 'Unknown'),
                        subtitle: Text(d.address),
                        onTap: () => widget.onSelectClassic(d),
                      );
                    },
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: _bleResults.length,
                    itemBuilder: (_, i) {
                      final r = _bleResults[i];
                      return ListTile(
                        leading: const Icon(Icons.bluetooth_searching, color: Color(0xFF00F0FF)),
                        title: Text(r.device.platformName),
                        subtitle: Text('${r.device.remoteId}  •  RSSI ${r.rssi}'),
                        onTap: () => widget.onSelectBle(r.device),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  final CommandConfig config;
  const SettingsScreen({super.key, required this.config});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _f, _b, _l, _r, _s, _s0, _s1, _s2, _s3, _s4;
  late String _lineEnd;

  @override
  void initState() {
    super.initState();
    final c = widget.config;
    _f = TextEditingController(text: c.forward);
    _b = TextEditingController(text: c.backward);
    _l = TextEditingController(text: c.left);
    _r = TextEditingController(text: c.right);
    _s = TextEditingController(text: c.stop);
    _s0 = TextEditingController(text: c.speed0);
    _s1 = TextEditingController(text: c.speed1);
    _s2 = TextEditingController(text: c.speed2);
    _s3 = TextEditingController(text: c.speed3);
    _s4 = TextEditingController(text: c.speed4);
    _lineEnd = c.lineEnding;
  }

  Widget _field(String label, TextEditingController ctrl) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: ctrl,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Custom Command Mapper'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save),
            onPressed: () {
              Navigator.pop(
                context,
                CommandConfig(
                  forward: _f.text,
                  backward: _b.text,
                  left: _l.text,
                  right: _r.text,
                  stop: _s.text,
                  speed0: _s0.text,
                  speed1: _s1.text,
                  speed2: _s2.text,
                  speed3: _s3.text,
                  speed4: _s4.text,
                  lineEnding: _lineEnd,
                ),
              );
            },
          )
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Direction Commands', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF00F0FF))),
          const SizedBox(height: 8),
          _field('Forward', _f),
          _field('Backward', _b),
          _field('Left', _l),
          _field('Right', _r),
          _field('Stop', _s),
          const SizedBox(height: 12),
          const Text('Speed Presets (0% to 100%)', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF00F0FF))),
          const SizedBox(height: 8),
          _field('0% (Stop)', _s0),
          _field('25% (1/4 Speed)', _s1),
          _field('50% (1/2 Speed)', _s2),
          _field('75% (3/4 Speed)', _s3),
          _field('100% (Max Speed)', _s4),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _lineEnd,
            decoration: const InputDecoration(labelText: 'Line Ending', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: '', child: Text('None (HC-05 default)')),
              DropdownMenuItem(value: '\n', child: Text('Newline (\\n)')),
              DropdownMenuItem(value: '\r\n', child: Text('CRLF (\\r\\n)')),
            ],
            onChanged: (v) => setState(() => _lineEnd = v ?? ''),
          ),
        ],
      ),
    );
  }
}
