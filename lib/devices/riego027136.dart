import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:caldensmartfabrica/devices/globales/credentials.dart';
import 'package:caldensmartfabrica/devices/globales/loggerble.dart';
import 'package:caldensmartfabrica/devices/globales/ota.dart';
import 'package:caldensmartfabrica/devices/globales/otaschedule.dart';
import 'package:caldensmartfabrica/devices/globales/params.dart';
import 'package:caldensmartfabrica/devices/globales/resmon.dart';
import 'package:caldensmartfabrica/devices/globales/tools.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:msgpack_dart/msgpack_dart.dart';
import '../master.dart';

//*- Riego 027136_IOT: datos globales -*\\
// Se definen acá (y no en master.dart) para que todo lo del 027136 viva en un
// solo archivo. loading.dart importa este archivo para la precarga.

/// Claves de IODEVICE en el orden del pliego (índices AWS 0–11).
const List<String> riegoOutputKeys = [
  'zone1',
  'zone2',
  'zone3',
  'zone4',
  'zone5',
  'zone6',
  'zone7',
  'zone8',
  'zone9',
  'zone10',
  'pool',
  'pump',
];

/// Estado funcional de cada salida (true = encendida), según IODEVICE.
Map<String, bool> riegoOutputs = {for (final k in riegoOutputKeys) k: false};

/// Zonas habilitadas para el usuario final (vars[3]): 2, 4, 6, 8 o 10.
int riegoZonesEnabled = 10;

/// vars[4]: 1 = alerta de alimentación activa.
bool riegoAlerta = false;
String riegoPeakVoltage = '-';
String riegoRmsVoltage = '-';
String riegoAdcVoltage = '-';
String riegoAdcRaw = '-';

/// Rutinas leídas de ROUTINE_CH.
List<Map<String, dynamic>> riegoRoutines = [];
//*- Riego 027136_IOT: datos globales -*\\

//*- Riego 027136_IOT: helpers -*\\
String riegoOutputLabel(String key) {
  if (key == 'pool') return 'Piscina';
  if (key == 'pump') return 'Bomba';
  return 'Zona ${key.replaceAll('zone', '')}';
}

/// Piscina y bomba siempre están disponibles; las zonas dependen de
/// zones_enabled.
bool riegoOutputEnabled(String key) {
  if (key == 'pool' || key == 'pump') return true;
  final n = int.tryParse(key.replaceAll('zone', '')) ?? 99;
  return n <= riegoZonesEnabled;
}

bool _riegoToBool(dynamic v) => v == true || v == 1 || v == '1';

Map<String, dynamic> _riegoDecodeMap(List<int> data) {
  final decoded = deserialize(Uint8List.fromList(data));
  return Map<String, dynamic>.from(decoded as Map);
}

/// IODEVICE (MessagePack): {"zone1": bool, ..., "pool": bool, "pump": bool}.
/// Las notificaciones pueden traer solo algunas claves: se mergean.
void processRiegoIO(List<int> data) {
  if (data.isEmpty) return;
  try {
    ioValues = data;
    final map = _riegoDecodeMap(data);
    printLog('IO 027136: $map', 'Amarillo');
    for (final key in riegoOutputKeys) {
      if (map.containsKey(key)) {
        riegoOutputs[key] = _riegoToBool(map[key]);
      }
    }
  } catch (e) {
    printLog('Error decodificando IODEVICE 027136: $e', 'rojo');
  }
}

/// vars (texto): 0:aws:burn:zonas:alerta:peak_voltage:rms_voltage:adc_voltage:adc_raw
/// Devuelve false si la lectura vino incompleta.
bool processRiegoVars(List<int> data) {
  try {
    varsValues = data;
    var fun = utf8.decode(data, allowMalformed: true);
    fun = fun.replaceAll(RegExp(r'[^\x20-\x7E]'), '');
    final parts = fun.split(':');
    printLog('Vars 027136: $parts', 'Amarillo');
    if (parts.length < 5) return false;

    awsInit = parts[1] == '1';
    burneoDone = parts[2] == '1';
    riegoZonesEnabled = int.tryParse(parts[3].trim()) ?? riegoZonesEnabled;
    riegoAlerta = parts[4] == '1';
    if (parts.length > 5) riegoAdcVoltage = parts[5];
    if (parts.length > 6) riegoRmsVoltage = parts[6];
    if (parts.length > 7) riegoPeakVoltage = parts[7];
    if (parts.length > 8) riegoAdcRaw = parts[8];
    return true;
  } catch (e) {
    printLog('Error procesando vars 027136: $e', 'rojo');
    return false;
  }
}

/// ROUTINE (MessagePack): {"routine1": {id, state, hour, minute, duration, day}, "count": n}
void processRiegoRoutines(List<int> data) {
  if (data.isEmpty) return;
  try {
    final map = _riegoDecodeMap(data);
    printLog('Rutinas 027136: $map', 'Amarillo');
    final List<Map<String, dynamic>> list = [];
    for (final entry in map.entries) {
      if (entry.value is Map) {
        list.add(Map<String, dynamic>.from(entry.value as Map));
      }
    }
    list.sort(
        (a, b) => ((a['id'] ?? 0) as num).compareTo((b['id'] ?? 0) as num));
    riegoRoutines = list;
  } catch (e) {
    printLog('Error decodificando rutinas 027136: $e', 'rojo');
  }
}

/// Lecturas iniciales del 027136. Cada una es tolerante a fallos para que la
/// página abra igual y se pueda releer desde ahí.
Future<void> riegoPrecharge() async {
  riegoOutputs = {for (final k in riegoOutputKeys) k: false};
  riegoRoutines = [];
  try {
    processRiegoIO(await bluetoothManager.ioUuid.read());
  } catch (e) {
    printLog('Error leyendo IODEVICE 027136: $e', 'rojo');
  }
  try {
    processRiegoVars(await bluetoothManager.varsUuid.read());
  } catch (e) {
    printLog('Error leyendo vars 027136: $e', 'rojo');
  }
  try {
    processRiegoRoutines(await bluetoothManager.routineUuid.read());
  } catch (e) {
    printLog('Error leyendo rutinas 027136: $e', 'rojo');
  }
}

/// Escribe en IODEVICE solo las claves a modificar (MessagePack).
Future<void> riegoWriteOutputs(Map<String, bool> outputs) async {
  printLog('IO 027136 -> $outputs');
  await bluetoothManager.ioUuid.write(serialize(outputs));
}

Map<String, bool> riegoAllOff() => {for (final k in riegoOutputKeys) k: false};

/// Comandos legacy por TOOLS: PRODUCTTYPE_IOT[cmd](dato).
Future<bool> riegoSendTool(int cmd, String data) async {
  final msg = '${DeviceManager.getProductCode(deviceName)}[$cmd]($data)';
  try {
    printLog('TOOLS 027136 -> $msg');
    await bluetoothManager.toolsUuid.write(msg.codeUnits);
    return true;
  } catch (e) {
    printLog('Error enviando $msg: $e', 'rojo');
    showToast('No se pudo enviar el comando al equipo');
    return false;
  }
}

/// Escribe un comando en ROUTINE_CH (MessagePack).
Future<void> riegoWriteRoutine(Map<String, dynamic> command) async {
  printLog('ROUTINE 027136 -> $command');
  await bluetoothManager.routineUuid.write(serialize(command));
}

const List<String> riegoDayLetters = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
//*- Riego 027136_IOT: helpers -*\\

class Riego027136Page extends StatefulWidget {
  const Riego027136Page({super.key});

  @override
  Riego027136PageState createState() => Riego027136PageState();
}

class Riego027136PageState extends State<Riego027136Page> {
  final String pc = DeviceManager.getProductCode(deviceName);
  final String sn = DeviceManager.extractSerialNumber(deviceName);
  final PageController _pageController = PageController(initialPage: 0);
  final bool canControl = (accessLevel >= 3 || owner == '');
  final List<StreamSubscription> _subs = [];
  int _selectedIndex = 0;

  // Burneo
  bool testingOUT = false;
  bool stateOUT = false;

  // Vars
  bool varsLoaded = false;

  // Prueba manual
  final TextEditingController _testSecondsController =
      TextEditingController(text: '180');
  bool _testRunning = false;
  bool _testCancel = false;
  bool _testWithPump = true;
  int _testCurrentZone = 0;
  int _testTotalZones = 0;
  int _testRemaining = 0;
  String _testStatus = '';

  // Nueva rutina
  String _rDevice = 'zone1';
  TimeOfDay _rTime = const TimeOfDay(hour: 8, minute: 0);
  final Set<int> _rDays = {};
  int _rState = 1;
  final TextEditingController _rDurationController =
      TextEditingController(text: '15');

  void _safeSetState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    varsLoaded = varsValues.isNotEmpty;

    if (bluetoothManager.newGeneration) {
      if (bluetoothManager.hasWifiService) subToWifiData();
    } else {
      updateWifiValues(toolsValues);
      subscribeToWifiStatus();
      if (bluetoothManager.hasWifiService) subToWifiData();
    }

    subToIO();
    subToRoutines();
  }

  @override
  void dispose() {
    if (_testRunning) {
      _testCancel = true;
      riegoWriteOutputs(riegoAllOff()).catchError((_) {});
    }
    for (final s in _subs) {
      s.cancel();
    }
    _pageController.dispose();
    _testSecondsController.dispose();
    _rDurationController.dispose();
    super.dispose();
  }

  //*- Suscripciones -*\\
  void updateWifiValues(List<int> data) {
    var fun = utf8.decode(data, allowMalformed: true);
    fun = fun.replaceAll(RegExp(r'[^\x20-\x7E]'), '');
    final parts = fun.split(':');
    if (parts[0] == 'WCS_CONNECTED') {
      nameOfWifi = parts.length > 1 ? parts[1] : '';
      isWifiConnected = true;
      _safeSetState(() {
        textState = 'CONECTADO';
        statusColor = Colors.green;
        wifiIcon = Icons.wifi;
      });
    } else if (parts[0] == 'WCS_DISCONNECTED') {
      isWifiConnected = false;
      _safeSetState(() {
        textState = 'DESCONECTADO';
        statusColor = Colors.red;
        wifiIcon = Icons.wifi_off;
      });

      if (atemp == true && parts.length > 1) {
        _safeSetState(() {
          wifiIcon = Icons.warning_amber_rounded;
          werror = true;
        });
        if (parts[1] == '202' || parts[1] == '15') {
          errorMessage = 'Contraseña incorrecta';
        } else if (parts[1] == '201') {
          errorMessage = 'La red especificada no existe';
        } else if (parts[1] == '1') {
          errorMessage = 'Error desconocido';
        } else {
          errorMessage = parts[1];
        }
        if (int.tryParse(parts[1]) != null) {
          errorSintax = getWifiErrorSintax(int.parse(parts[1]));
        }
      }
    }
    _safeSetState(() {});
  }

  void subscribeToWifiStatus() async {
    try {
      final wifiSub = bluetoothManager.toolsUuid.onValueReceived
          .listen((List<int> status) => updateWifiValues(status));
      _subs.add(wifiSub);
      bluetoothManager.device.cancelWhenDisconnected(wifiSub);
      await bluetoothManager.toolsUuid.setNotifyValue(true);
    } catch (e) {
      printLog('Error suscribiendo a TOOLS: $e', 'rojo');
    }
  }

  void subToWifiData() async {
    try {
      final wifiSub = bluetoothManager.wifiDataUuid.onValueReceived
          .listen((List<int> data) {
        final appMap = _riegoDecodeMap(data);
        printLog('Datos WiFi recibidos: $appMap');
        bluetoothManager.data.addAll(appMap);
        if (appMap['wcs'] == true) {
          nameOfWifi = (appMap['ssid'] ?? '').toString();
          isWifiConnected = true;
          _safeSetState(() {
            textState = 'CONECTADO';
            statusColor = Colors.green;
            wifiIcon = Icons.wifi;
          });
        } else if (appMap['wcs'] == false) {
          isWifiConnected = false;
          _safeSetState(() {
            textState = 'DESCONECTADO';
            statusColor = Colors.red;
            wifiIcon = Icons.wifi_off;
          });
          if (atemp == true) {
            final code = appMap['wifi_codes'];
            _safeSetState(() {
              wifiIcon = Icons.warning_amber_rounded;
              werror = true;
            });
            if (code == 202 || code == 15) {
              errorMessage = 'Contraseña incorrecta';
            } else if (code == 201) {
              errorMessage = 'La red especificada no existe';
            } else if (code == 1) {
              errorMessage = 'Error desconocido';
            } else {
              errorMessage = code.toString();
            }
            if (code is int) errorSintax = getWifiErrorSintax(code);
          }
        }
      });
      _subs.add(wifiSub);
      bluetoothManager.device.cancelWhenDisconnected(wifiSub);
      await bluetoothManager.wifiDataUuid.setNotifyValue(true);
    } catch (e) {
      printLog('Error suscribiendo a WIFI_DATA: $e', 'rojo');
    }
  }

  void subToIO() async {
    try {
      final ioSub = bluetoothManager.ioUuid.onValueReceived.listen((data) {
        processRiegoIO(data);
        _safeSetState(() {});
      });
      _subs.add(ioSub);
      bluetoothManager.device.cancelWhenDisconnected(ioSub);
      await bluetoothManager.ioUuid.setNotifyValue(true);
    } catch (e) {
      printLog('Error suscribiendo a IODEVICE: $e', 'rojo');
    }
  }

  void subToRoutines() async {
    try {
      final rSub = bluetoothManager.routineUuid.onValueReceived.listen((data) {
        processRiegoRoutines(data);
        _safeSetState(() {});
      });
      _subs.add(rSub);
      bluetoothManager.device.cancelWhenDisconnected(rSub);
      await bluetoothManager.routineUuid.setNotifyValue(true);
    } catch (e) {
      printLog('Error suscribiendo a ROUTINE: $e', 'rojo');
    }
  }

  //*- Acciones -*\\
  Future<void> _setOutput(String key, bool value) async {
    _safeSetState(() => riegoOutputs[key] = value);
    try {
      await riegoWriteOutputs({key: value});
      registerActivity(pc, sn,
          '${value ? 'Se encendió' : 'Se apagó'} ${riegoOutputLabel(key)}');
    } catch (e) {
      printLog('Error escribiendo IO: $e', 'rojo');
      showToast('No se pudo enviar el comando');
    }
  }

  Future<void> _allOff() async {
    try {
      await riegoWriteOutputs(riegoAllOff());
      _safeSetState(() => riegoOutputs = riegoAllOff());
      registerActivity(pc, sn, 'Se apagaron todas las salidas');
    } catch (e) {
      showToast('No se pudo enviar el comando');
    }
  }

  Future<void> _rereadVars() async {
    try {
      final ok = processRiegoVars(await bluetoothManager.varsUuid.read());
      _safeSetState(() => varsLoaded = ok);
      if (!ok) showToast('Lectura de variables incompleta');
    } catch (e) {
      showToast('Error leyendo variables');
    }
  }

  Future<void> _rereadIO() async {
    try {
      processRiegoIO(await bluetoothManager.ioUuid.read());
      _safeSetState(() {});
    } catch (e) {
      showToast('Error leyendo salidas');
    }
  }

  Future<void> _rereadRoutines() async {
    try {
      processRiegoRoutines(await bluetoothManager.routineUuid.read());
      _safeSetState(() {});
    } catch (e) {
      showToast('Error leyendo rutinas');
    }
  }

  Future<void> _setZonesEnabled(int n) async {
    final ok = await riegoSendTool(16, '$n');
    if (!ok) return;
    _safeSetState(() => riegoZonesEnabled = n);
    registerActivity(pc, sn, 'Se configuraron $n zonas habilitadas');
    await Future.delayed(const Duration(milliseconds: 700));
    await _rereadVars();
  }

  /// Espera [seconds] segundos cortando antes si se cancela la prueba.
  Future<void> _testWait(int seconds) async {
    for (int r = seconds; r > 0 && !_testCancel; r--) {
      _safeSetState(() => _testRemaining = r);
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  /// Rutina predefinida «Prueba manual»: enciende cada zona habilitada durante
  /// el tiempo configurado (180 s por defecto), una por vez, y al final apaga
  /// todo. La secuencia la maneja la app.
  Future<void> _runManualTest() async {
    final secs = int.tryParse(_testSecondsController.text.trim()) ?? 0;
    if (secs <= 0) {
      showToast('Ingresá un tiempo por zona válido (segundos)');
      return;
    }
    final int zones = riegoZonesEnabled.clamp(1, 10).toInt();
    _safeSetState(() {
      _testRunning = true;
      _testCancel = false;
      _testTotalZones = zones;
      _testCurrentZone = 0;
      _testStatus = 'Apagando salidas...';
    });
    registerActivity(pc, sn,
        'Se inició la prueba manual ($zones zonas, $secs s por zona${_testWithPump ? ', con bomba' : ''})');

    try {
      await riegoWriteOutputs(riegoAllOff());
      for (int z = 1; z <= zones && !_testCancel; z++) {
        final key = 'zone$z';
        _safeSetState(() {
          _testCurrentZone = z;
          _testStatus = 'Zona $z encendida';
        });
        await riegoWriteOutputs({key: true});

        if (_testWithPump) {
          _safeSetState(() => _testStatus = 'Zona $z encendida · bomba en 3 s');
          await _testWait(3);
          if (_testCancel) break;
          await riegoWriteOutputs({'pump': true});
          _safeSetState(() => _testStatus = 'Zona $z + bomba encendidas');
        }

        await _testWait(secs);

        if (_testWithPump) {
          await riegoWriteOutputs({'pump': false});
          _safeSetState(() => _testStatus = 'Bomba apagada · zona $z en 3 s');
          await _testWait(3);
        }
        await riegoWriteOutputs({key: false});
      }
    } catch (e) {
      printLog('Error en la prueba manual: $e', 'rojo');
      showToast('Error durante la prueba manual');
    } finally {
      try {
        if (_testWithPump && (riegoOutputs['pump'] ?? false) && mounted) {
          await riegoWriteOutputs({'pump': false});
          await Future.delayed(const Duration(seconds: 3));
        }
        await riegoWriteOutputs(riegoAllOff());
      } catch (_) {}
      final cancelled = _testCancel;
      registerActivity(
          pc,
          sn,
          cancelled
              ? 'Se detuvo la prueba manual'
              : 'Finalizó la prueba manual');
      _safeSetState(() {
        _testRunning = false;
        _testRemaining = 0;
        _testStatus = cancelled ? 'Prueba detenida' : 'Prueba finalizada';
      });
    }
  }

  int _nextRoutineId() {
    final used = riegoRoutines
        .map((r) => int.tryParse((r['id'] ?? '').toString()))
        .whereType<int>()
        .toSet();
    for (int i = 0; i < 256; i++) {
      if (!used.contains(i)) return i;
    }
    return 0;
  }

  Future<void> _createRoutine() async {
    final minutes = int.tryParse(_rDurationController.text.trim()) ?? 0;
    if (minutes <= 0) {
      showToast('La duración debe ser mayor a cero');
      return;
    }
    if (_rDays.isEmpty) {
      showToast('Seleccioná al menos un día');
      return;
    }
    final days = _rDays.toList()..sort();
    final id = _nextRoutineId();
    final command = <String, dynamic>{
      'cmd': 'create',
      'id': id,
      'device': _rDevice,
      'state': _rState,
      'hour': _rTime.hour,
      'minute': _rTime.minute,
      'duration': minutes * 60,
      'day': days,
    };
    try {
      await riegoWriteRoutine(command);
      registerActivity(pc, sn,
          'Se creó la rutina $id: ${riegoOutputLabel(_rDevice)} ${_fmtTime(_rTime.hour, _rTime.minute)} $minutes min días $days');
      showToast('Rutina enviada');
      await Future.delayed(const Duration(milliseconds: 600));
      await _rereadRoutines();
    } catch (e) {
      printLog('Error creando rutina: $e', 'rojo');
      showToast('No se pudo enviar la rutina');
    }
  }

  Future<void> _deleteRoutine(dynamic id) async {
    try {
      await riegoWriteRoutine({'cmd': 'delete', 'id': id});
      registerActivity(pc, sn, 'Se eliminó la rutina $id');
      await Future.delayed(const Duration(milliseconds: 600));
      await _rereadRoutines();
    } catch (e) {
      showToast('No se pudo eliminar la rutina');
    }
  }

  void mandarBurneo() async {
    const String url =
        'https://script.google.com/macros/s/AKfycbyESEF-o_iBAotpLi7gszSfelJVLlJbrgSVSiMYWYaHfC8io5fJ2tlAKkGpH7iJYK3p0Q/exec';
    final Map<String, dynamic> queryParams = {
      'productCode': pc,
      'serialNumber': sn,
      'Legajo': legajoConectado,
      'out0': stateOUT.toString(),
      'date': DateTime.now().toIso8601String()
    };
    final Uri uri = Uri.parse(url).replace(queryParameters: queryParams);
    try {
      final response = await http.get(uri);
      printLog('Burneo sheet: ${response.statusCode}');
    } catch (e) {
      printLog('Error mandando burneo a la sheet: $e', 'rojo');
    }
  }

  String _fmtTime(dynamic h, dynamic m) =>
      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

  String _fmtDuration(dynamic seconds) {
    final s = int.tryParse(seconds.toString()) ?? 0;
    if (s % 60 == 0) return '${s ~/ 60} min';
    return '${s ~/ 60} min ${s % 60} s';
  }

  String _fmtDays(dynamic days) {
    if (days is! List) return '-';
    return days
        .map((d) => int.tryParse(d.toString()) ?? 0)
        .where((d) => d >= 1 && d <= 7)
        .map((d) => riegoDayLetters[d - 1])
        .join(' ');
  }

  //*- Navegación -*\\
  int _getPageIndex(String pageType) {
    int index = 0;
    if (pageType == 'tools') return index;
    index++;
    if (accessLevel > 1) {
      if (pageType == 'params') return index;
      index++;
    }
    if (pageType == 'control') return index;
    index++;
    if (pageType == 'rutinas') return index;
    index++;
    if (accessLevel > 1) {
      if (pageType == 'burneo') return index;
      index++;
      if (pageType == 'creds') return index;
      index++;
    }
    if (bluetoothManager.hasLoggerBle) {
      if (pageType == 'logger') return index;
      index++;
    }
    if (bluetoothManager.hasResourceMonitor) {
      if (pageType == 'monitor') return index;
      index++;
    }
    if (pageType == 'otaschedule') return index;
    index++;
    if (pageType == 'ota') return index;
    return 0;
  }

  void _navigateToTab(int targetIndex) {
    if ((targetIndex - _selectedIndex).abs() > 1) {
      _pageController.jumpToPage(targetIndex);
    } else {
      _pageController.animateToPage(
        targetIndex,
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeInOut,
      );
    }
    setState(() => _selectedIndex = targetIndex);
  }

  Widget _menuTile(IconData icon, String title, String page) {
    return ListTile(
      leading: Icon(icon, color: color4),
      title: Text(title, style: const TextStyle(color: color4)),
      onTap: () {
        Navigator.pop(context);
        _navigateToTab(_getPageIndex(page));
      },
    );
  }

  void _showCompleteMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: color1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (BuildContext context) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.8,
          ),
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Menú de navegación',
                  style: TextStyle(
                    color: color4,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 20),
                _menuTile(Icons.settings, 'Herramientas', 'tools'),
                if (accessLevel > 1)
                  _menuTile(Icons.star, 'Parámetros', 'params'),
                _menuTile(Icons.water_drop, 'Control', 'control'),
                _menuTile(Icons.schedule, 'Rutinas y prueba manual', 'rutinas'),
                if (accessLevel > 1) ...[
                  _menuTile(Icons.build, 'Burneo', 'burneo'),
                  _menuTile(Icons.person, 'Credenciales', 'creds'),
                ],
                if (bluetoothManager.hasLoggerBle)
                  _menuTile(Icons.receipt_long, 'Logger BLE', 'logger'),
                if (bluetoothManager.hasResourceMonitor)
                  _menuTile(Icons.monitor, 'Resource Monitor', 'monitor'),
                _menuTile(Icons.schedule_send, 'OTA Schedule', 'otaschedule'),
                _menuTile(Icons.send, 'OTA', 'ota'),
              ],
            ),
          ),
        );
      },
    );
  }

  //*- Visual: piezas -*\\
  BoxDecoration get _cardDecoration => BoxDecoration(
        color: color0,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color1, width: 5),
      );

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: color0,
          fontSize: 22,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _outputTile(String key, double width) {
    final bool on = riegoOutputs[key] ?? false;
    final bool enabled = riegoOutputEnabled(key);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      width: width * 0.9,
      decoration: _cardDecoration,
      child: Row(
        children: [
          Icon(
            key == 'pump'
                ? Icons.settings_input_component
                : key == 'pool'
                    ? Icons.pool
                    : Icons.water_drop,
            color: on ? Colors.lightBlueAccent : color4,
            size: 30,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  riegoOutputLabel(key),
                  style: const TextStyle(
                    color: color4,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  enabled
                      ? 'Habilitada para el usuario'
                      : 'Bloqueada para el usuario',
                  style: TextStyle(
                    color: enabled ? Colors.greenAccent : Colors.redAccent,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (canControl)
            Switch(
              activeThumbColor: color4,
              activeTrackColor: color1,
              inactiveThumbColor: color1,
              inactiveTrackColor: color4,
              value: on,
              onChanged: _testRunning ? null : (v) => _setOutput(key, v),
            )
          else
            Text(
              on ? 'ON' : 'OFF',
              style: const TextStyle(color: color4, fontSize: 18),
            ),
        ],
      ),
    );
  }

  Widget _varsCard() {
    TextSpan line(String label, String value, {Color? color}) => TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: '$value\n', style: TextStyle(color: color)),
          ],
        );
    return buildText(
      text: '',
      fontSize: 16,
      textAlign: TextAlign.left,
      textSpans: [
        line('AWS inicializado', awsInit ? 'SI' : 'NO'),
        line('Burneo finalizado', burneoDone ? 'SI' : 'NO'),
        line('Zonas habilitadas', '$riegoZonesEnabled'),
        line('Alerta de alimentación', riegoAlerta ? 'ACTIVA' : 'Inactiva',
            color: riegoAlerta ? Colors.redAccent : Colors.greenAccent),
        line('Tensión de pico', riegoPeakVoltage),
        line('Tensión RMS', riegoRmsVoltage),
        line('Tensión ADC', riegoAdcVoltage),
        line('ADC crudo', riegoAdcRaw),
      ],
    );
  }

  //*- Visual: páginas -*\\
  Widget _controlPage(double width) {
    return Scaffold(
      backgroundColor: color4,
      body: SingleChildScrollView(
        child: Center(
          child: Column(
            children: [
              const SizedBox(height: 10),
              if (riegoAlerta)
                Container(
                  width: width * 0.9,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    '⚠ Alerta de alimentación activa',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
              _sectionTitle('Salidas'),
              const Text(
                'Control directo, sin exclusividad ni retardo de bomba.',
                textAlign: TextAlign.center,
                style: TextStyle(color: color0, fontSize: 14),
              ),
              const SizedBox(height: 10),
              for (final key in riegoOutputKeys) _outputTile(key, width),
              const SizedBox(height: 10),
              if (canControl)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    buildButton(
                      text: 'Apagar todo',
                      onPressed: _testRunning ? null : _allOff,
                    ),
                    buildButton(text: 'Releer', onPressed: _rereadIO),
                  ],
                ),
              if (accessLevel > 1) ...[
                _sectionTitle('Zonas habilitadas para el usuario final'),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    for (final n in [2, 4, 6, 8, 10])
                      ChoiceChip(
                        label: Text('$n'),
                        selected: riegoZonesEnabled == n,
                        onSelected: (_) => _setZonesEnabled(n),
                        selectedColor: color1,
                        backgroundColor: color0,
                        labelStyle: TextStyle(
                          color: riegoZonesEnabled == n ? color4 : color1,
                          fontWeight: FontWeight.bold,
                        ),
                        checkmarkColor: color4,
                      ),
                  ],
                ),
              ],
              _sectionTitle('Variables del equipo'),
              if (!varsLoaded)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Lectura de variables incompleta',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              _varsCard(),
              buildButton(text: 'Releer variables', onPressed: _rereadVars),
              Padding(
                padding: EdgeInsets.only(bottom: bottomBarHeight + 80),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _routinesPage(double width) {
    final String progress = _testRunning
        ? 'Zona $_testCurrentZone de $_testTotalZones · ${_testRemaining ~/ 60}:${(_testRemaining % 60).toString().padLeft(2, '0')}\n$_testStatus'
        : _testStatus;

    return Scaffold(
      backgroundColor: color4,
      body: SingleChildScrollView(
        child: Center(
          child: Column(
            children: [
              //*- Prueba manual -*\\
              _sectionTitle('Prueba manual'),
              buildText(
                text:
                    'Enciende de a una las $riegoZonesEnabled zonas habilitadas, durante el tiempo indicado cada una, y al terminar apaga todo.',
              ),
              if (!_testRunning) ...[
                buildTextField(
                  controller: _testSecondsController,
                  label: 'Tiempo por zona (segundos)',
                  hint: '180',
                  keyboard: TextInputType.number,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Encender bomba (retardo 3 s)',
                      style: TextStyle(color: color0, fontSize: 15),
                    ),
                    Switch(
                      activeThumbColor: color4,
                      activeTrackColor: color1,
                      inactiveThumbColor: color1,
                      inactiveTrackColor: color4,
                      trackOutlineColor: const WidgetStatePropertyAll(color1),
                      value: _testWithPump,
                      onChanged: (v) => setState(() => _testWithPump = v),
                    ),
                  ],
                ),
              ],
              if (progress.isNotEmpty) buildText(text: progress, fontSize: 18),
              if (canControl)
                buildButton(
                  text:
                      _testRunning ? 'Detener prueba' : 'Iniciar prueba manual',
                  onPressed: () {
                    if (_testRunning) {
                      setState(() {
                        _testCancel = true;
                        _testStatus = 'Deteniendo...';
                      });
                    } else {
                      _runManualTest();
                    }
                  },
                ),
              const Divider(color: color1, thickness: 2, height: 40),

              //*- Rutinas guardadas -*\\
              _sectionTitle('Rutinas en el equipo (${riegoRoutines.length})'),
              if (riegoRoutines.isEmpty)
                buildText(text: 'El equipo no tiene rutinas guardadas.'),
              for (final r in riegoRoutines)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 5),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  width: width * 0.9,
                  decoration: _cardDecoration,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'ID ${r['id']} · ${r['device'] != null ? riegoOutputLabel(r['device'].toString()) : 'Salida s/d'}\n'
                          '${_riegoToBool(r['state']) ? 'Encender' : 'Apagar'} a las ${_fmtTime(r['hour'], r['minute'])} · ${_fmtDuration(r['duration'])}\n'
                          'Días: ${_fmtDays(r['day'])}',
                          style: const TextStyle(color: color4, fontSize: 15),
                        ),
                      ),
                      if (canControl)
                        IconButton(
                          icon: const Icon(Icons.delete, color: color4),
                          onPressed: () => _deleteRoutine(r['id']),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              buildButton(text: 'Releer rutinas', onPressed: _rereadRoutines),
              const Divider(color: color1, thickness: 2, height: 40),

              //*- Nueva rutina -*\\
              if (canControl) ...[
                _sectionTitle('Nueva rutina'),
                Container(
                  width: width * 0.9,
                  padding: const EdgeInsets.all(16),
                  decoration: _cardDecoration,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Salida',
                          style: TextStyle(color: color4, fontSize: 16)),
                      DropdownButton<String>(
                        value: _rDevice,
                        isExpanded: true,
                        dropdownColor: color0,
                        style: const TextStyle(color: color4, fontSize: 18),
                        items: [
                          for (final key
                              in riegoOutputKeys.where((k) => k != 'pump'))
                            DropdownMenuItem(
                              value: key,
                              child: Text(
                                '${riegoOutputLabel(key)}${riegoOutputEnabled(key) ? '' : ' (bloqueada)'}',
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _rDevice = v ?? _rDevice),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text('Horario:',
                              style: TextStyle(color: color4, fontSize: 16)),
                          const SizedBox(width: 10),
                          TextButton(
                            onPressed: () async {
                              final t = await showTimePicker(
                                context: context,
                                initialTime: _rTime,
                              );
                              if (t != null) setState(() => _rTime = t);
                            },
                            child: Text(
                              _fmtTime(_rTime.hour, _rTime.minute),
                              style: const TextStyle(
                                color: color4,
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Text('Días',
                          style: TextStyle(color: color4, fontSize: 16)),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (int d = 1; d <= 7; d++)
                            FilterChip(
                              label: Text(riegoDayLetters[d - 1]),
                              selected: _rDays.contains(d),
                              onSelected: (sel) => setState(
                                  () => sel ? _rDays.add(d) : _rDays.remove(d)),
                              selectedColor: color1,
                              backgroundColor: color4,
                              labelStyle: TextStyle(
                                color: _rDays.contains(d) ? color4 : color0,
                              ),
                              checkmarkColor: color4,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text('Acción',
                          style: TextStyle(color: color4, fontSize: 16)),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Encender'),
                            selected: _rState == 1,
                            onSelected: (_) => setState(() => _rState = 1),
                            selectedColor: color1,
                            backgroundColor: color4,
                            labelStyle: TextStyle(
                                color: _rState == 1 ? color4 : color0),
                          ),
                          ChoiceChip(
                            label: const Text('Apagar'),
                            selected: _rState == 0,
                            onSelected: (_) => setState(() => _rState = 0),
                            selectedColor: color1,
                            backgroundColor: color4,
                            labelStyle: TextStyle(
                                color: _rState == 0 ? color4 : color0),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                buildTextField(
                  controller: _rDurationController,
                  label: 'Duración (minutos)',
                  hint: '15',
                  keyboard: TextInputType.number,
                  widthFactor: 0.9,
                ),
                buildButton(
                  text: 'Guardar rutina en el equipo',
                  onPressed: _createRoutine,
                ),
              ],
              Padding(
                padding: EdgeInsets.only(bottom: bottomBarHeight + 80),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _burnPage() {
    return Scaffold(
      backgroundColor: color4,
      body: Center(
        child: SingleChildScrollView(
          child: Column(
            children: [
              const SizedBox(height: 150),
              buildText(
                text: '',
                textSpans: [
                  const TextSpan(
                    text: '¿Burneo realizado?\n',
                    style: TextStyle(
                      color: color4,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextSpan(
                    text: burneoDone ? 'SI' : 'NO',
                    style: TextStyle(
                      color: burneoDone ? color4 : const Color(0xffFF0000),
                    ),
                  ),
                ],
                fontSize: 20.0,
              ),
              const SizedBox(height: 30),
              buildButton(
                text: 'Probar salidas',
                onPressed: () async {
                  final ok = await riegoSendTool(15, '0');
                  if (!ok) return;
                  registerActivity(pc, sn, 'Se envio el testeo de salidas');
                  _safeSetState(() => testingOUT = true);
                },
              ),
              if (testingOUT) ...[
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Funcionamiento de las salidas: ',
                      style: TextStyle(fontSize: 15.0, color: color0),
                    ),
                    Switch(
                      activeThumbColor: color4,
                      activeTrackColor: color1,
                      inactiveThumbColor: color1,
                      inactiveTrackColor: color4,
                      trackOutlineColor: const WidgetStatePropertyAll(color1),
                      thumbIcon: WidgetStateProperty.resolveWith<Icon?>(
                        (Set<WidgetState> states) {
                          if (states.contains(WidgetState.selected)) {
                            return const Icon(Icons.check, color: color1);
                          }
                          return const Icon(Icons.close, color: color4);
                        },
                      ),
                      value: stateOUT,
                      onChanged: (value) => setState(() => stateOUT = value),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              buildButton(
                text: 'Enviar burneo',
                onPressed: () async {
                  if (!testingOUT) {
                    showToast('Primero probar salidas');
                    return;
                  }
                  final ok = await riegoSendTool(15, '1');
                  if (!ok) return;
                  registerActivity(pc, sn, 'Se envio el burneo');
                  mandarBurneo();
                  await Future.delayed(const Duration(seconds: 1));
                  await _rereadVars();
                },
              ),
              const SizedBox(height: 200),
            ],
          ),
        ),
      ),
    );
  }

  void _disconnect(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          backgroundColor: color1,
          content: Row(
            children: [
              Image.asset(
                  EasterEggs.legajosMeme.contains(legajoConectado)
                      ? 'assets/eg/DSC.gif'
                      : 'assets/Loading.gif',
                  width: 100,
                  height: 100),
              Container(
                margin: const EdgeInsets.only(left: 15),
                child: const Text(
                  "Desconectando...",
                  style: TextStyle(color: color4),
                ),
              ),
            ],
          ),
        );
      },
    );
    Future.delayed(const Duration(seconds: 2), () async {
      await bluetoothManager.device.disconnect();
      if (context.mounted) {
        Navigator.pop(context);
        Navigator.pushReplacementNamed(context, '/menu');
      }
    });
  }

  //! VISUAL
  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.of(context).size.width;

    final List<Widget> pages = [
      const ToolsPage(),
      if (accessLevel > 1) const ParamsTab(),
      _controlPage(width),
      _routinesPage(width),
      if (accessLevel > 1) ...[
        _burnPage(),
        const CredsTab(),
      ],
      if (bluetoothManager.hasLoggerBle) const LoggerBlePage(),
      if (bluetoothManager.hasResourceMonitor) const ResourceMonitorPage(),
      const OtaScheduleTab(),
      const OtaTab(),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) => _disconnect(context),
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: color1,
          title: Text(
            deviceName,
            style: const TextStyle(color: color4),
            overflow: TextOverflow.ellipsis,
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new),
            color: color4,
            onPressed: () => _disconnect(context),
          ),
          actions: [
            IconButton(
              icon: Icon(wifiIcon, color: color4),
              onPressed: () => wifiText(context),
            ),
          ],
        ),
        backgroundColor: color4,
        resizeToAvoidBottomInset: false,
        body: Stack(
          alignment: AlignmentDirectional.center,
          children: [
            PageView(
              controller: _pageController,
              onPageChanged: (index) => setState(() => _selectedIndex = index),
              children: pages,
            ),
            Positioned(
              right: 20,
              bottom: 20,
              child: FloatingActionButton(
                onPressed: _showCompleteMenu,
                backgroundColor: color2,
                child: const Icon(Icons.menu, color: color4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
