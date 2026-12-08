import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:caldensmartfabrica/devices/globales/credentials.dart';
import 'package:caldensmartfabrica/devices/globales/loggerble.dart';
import 'package:caldensmartfabrica/devices/globales/ota.dart';
import 'package:caldensmartfabrica/devices/globales/otaschedule.dart';
import 'package:caldensmartfabrica/devices/globales/params.dart';
import 'package:caldensmartfabrica/devices/globales/resmon.dart';
import 'package:caldensmartfabrica/devices/globales/tools.dart';
import 'package:flutter/material.dart';
import 'package:msgpack_dart/msgpack_dart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:csv/csv.dart';
import '../aws/dynamo/dynamo.dart';
import '../master.dart';

class CalefactoresPage extends StatefulWidget {
  const CalefactoresPage({super.key});

  @override
  CalefactoresPageState createState() => CalefactoresPageState();
}

class CalefactoresPageState extends State<CalefactoresPage> {
  final TextEditingController valvePulseTimeController =
      TextEditingController();
  final TextEditingController roomTempController = TextEditingController();
  final TextEditingController distanceOnController =
      TextEditingController(text: distanceOn);
  final TextEditingController distanceOffController =
      TextEditingController(text: distanceOff);
  final TextEditingController cicleController = TextEditingController();
  final TextEditingController timeController = TextEditingController();
  final TextEditingController timedOpenningController = TextEditingController();
  final PageController _pageController = PageController(initialPage: 0);
  int _selectedIndex = 0;
  bool ignite = false;
  bool recording = false;
  List<List<dynamic>> recordedData = [];
  Timer? recordTimer;

  final bool canControl = (accessLevel >= 3 || owner == '');

  final String pc = DeviceManager.getProductCode(deviceName);
  final String sn = DeviceManager.extractSerialNumber(deviceName);
  final bool newGen = bluetoothManager.newGeneration;

  //LOCAL DATA
  bool _wstatus = false;
  bool _fstatus = false;
  double _wtemp = 0.0;
  String _actualTemp = '0';
  bool _tempmap = false;
  int _offsetTemp = 0;
  bool _manualmode = false;
  int _sparkSpeed = 64;
  int _valvePulseTime = 5;

  // Regulación de corriente pico (027000_IOT). Reemplaza al selector de tensión.
  // Old gen (confirmado por firmware): TOOLS 027000_IOT[22](0-255), vars[13] = ipeak.
  // TODO(firmware): confirmar la clave MessagePack para new gen.
  static const int kCurrentRegMin = 0;
  static const int kCurrentRegMax = 255;
  static const int kCurrentRegDefault = 128;
  static const int kCurrentRegToolsCmd = 22;
  static const String kCurrentRegKey = 'current_regulation';
  int _currentRegulation = kCurrentRegDefault;

  // Obtener el índice correcto para cada página
  int _getPageIndex(String pageType) {
    int index = 0;

    // Tools page (siempre presente)
    if (pageType == 'tools') return index;
    index++;

    // Params page (solo si accessLevel > 1)
    if (accessLevel > 1) {
      if (pageType == 'params') return index;
      index++;
    }

    // Control page (siempre presente)
    if (pageType == 'control') return index;
    index++;

    // Creds page (solo si accessLevel > 1)
    if (accessLevel > 1) {
      if (pageType == 'creds') return index;
      index++;
    }

    // Logger BLE page (si disponible)
    if (bluetoothManager.hasLoggerBle) {
      if (pageType == 'logger') return index;
      index++;
    }

    // Resource Monitor page (si disponible)
    if (bluetoothManager.hasResourceMonitor) {
      if (pageType == 'monitor') return index;
      index++;
    }

    if (pageType == 'otaschedule') return index;
    index++;

    // OTA page (siempre presente)
    if (pageType == 'ota') return index;

    return 0; // fallback
  }

  void _showCompleteMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: color1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true, // Permite controlar el tamaño del BottomSheet
      builder: (BuildContext context) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height *
                0.8, // Máximo 80% de la pantalla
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
                // Tools page (siempre disponible)
                ListTile(
                  leading: const Icon(Icons.settings, color: color4),
                  title: const Text('Herramientas',
                      style: TextStyle(color: color4)),
                  onTap: () {
                    Navigator.pop(context);
                    _navigateToTab(_getPageIndex('tools'));
                  },
                ),
                // Params page (solo si accessLevel > 1)
                if (accessLevel > 1)
                  ListTile(
                    leading: const Icon(Icons.star, color: color4),
                    title: const Text('Parámetros',
                        style: TextStyle(color: color4)),
                    onTap: () {
                      Navigator.pop(context);
                      _navigateToTab(_getPageIndex('params'));
                    },
                  ),
                // Control page (siempre disponible)
                ListTile(
                  leading: const Icon(Icons.thermostat, color: color4),
                  title: const Text('Control', style: TextStyle(color: color4)),
                  onTap: () {
                    Navigator.pop(context);
                    _navigateToTab(_getPageIndex('control'));
                  },
                ),
                // Creds page (solo si accessLevel > 1)
                if (accessLevel > 1)
                  ListTile(
                    leading: const Icon(Icons.person, color: color4),
                    title: const Text('Credenciales',
                        style: TextStyle(color: color4)),
                    onTap: () {
                      Navigator.pop(context);
                      _navigateToTab(_getPageIndex('creds'));
                    },
                  ),
                // Logger BLE page (si disponible)
                if (bluetoothManager.hasLoggerBle)
                  ListTile(
                    leading: const Icon(Icons.receipt_long, color: color4),
                    title: const Text('Logger BLE',
                        style: TextStyle(color: color4)),
                    onTap: () {
                      Navigator.pop(context);
                      _navigateToTab(_getPageIndex('logger'));
                    },
                  ),
                // Resource Monitor page (si disponible)
                if (bluetoothManager.hasResourceMonitor)
                  ListTile(
                    leading: const Icon(Icons.monitor, color: color4),
                    title: const Text('Resource Monitor',
                        style: TextStyle(color: color4)),
                    onTap: () {
                      Navigator.pop(context);
                      _navigateToTab(_getPageIndex('monitor'));
                    },
                  ),
                // OTA page (siempre disponible)
                ListTile(
                  leading: const Icon(Icons.schedule_send, color: color4),
                  title: const Text('OTA Schedule',
                      style: TextStyle(color: color4)),
                  onTap: () {
                    Navigator.pop(context);
                    _navigateToTab(_getPageIndex('otaschedule'));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.send, color: color4),
                  title: const Text('OTA', style: TextStyle(color: color4)),
                  onTap: () {
                    Navigator.pop(context);
                    _navigateToTab(_getPageIndex('ota'));
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // Navegar a una pestaña específica
  void _navigateToTab(int targetIndex) {
    printLog('=== NAVIGATING TO TAB: $targetIndex ===');
    if ((targetIndex - _selectedIndex).abs() > 1) {
      _pageController.jumpToPage(targetIndex);
    } else {
      _pageController.animateToPage(
        targetIndex,
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeInOut,
      );
    }
    setState(() {
      _selectedIndex = targetIndex;
    });
  }

  void processValues() {
    if (newGen) {
      printLog('Procesando valores: ${bluetoothManager.data}');
      setState(() {
        bluetoothManager.data.containsKey('w_status')
            ? _wstatus = bluetoothManager.data['w_status'] ?? false
            : null;
        bluetoothManager.data.containsKey('f_status')
            ? _fstatus = bluetoothManager.data['f_status'] ?? false
            : null;
        bluetoothManager.data.containsKey('w_temp')
            ? _wtemp = double.tryParse(
                    (bluetoothManager.data['w_temp'] ?? 0).toString()) ??
                0.0
            : null;
        bluetoothManager.data.containsKey('actual_temp')
            ? _actualTemp =
                (bluetoothManager.data['actual_temp'] ?? '0').toString()
            : null;
        bluetoothManager.data.containsKey('temp_map')
            ? _tempmap = bluetoothManager.data['temp_map'] ?? false
            : null;
        bluetoothManager.data.containsKey('offset_temp')
            ? _offsetTemp = int.tryParse(
                    (bluetoothManager.data['offset_temp'] ?? 0).toString()) ??
                0
            : null;
        bluetoothManager.data.containsKey('manual_mode')
            ? _manualmode = bluetoothManager.data['manual_mode'] ?? false
            : null;
        bluetoothManager.data.containsKey('spark_speed')
            ? _sparkSpeed = int.tryParse(
                    (bluetoothManager.data['spark_speed'] ?? 64).toString()) ??
                64
            : null;
        bluetoothManager.data.containsKey('valve_pulse_time')
            ? _valvePulseTime = int.tryParse(
                    (bluetoothManager.data['valve_pulse_time'] ?? 5)
                        .toString()) ??
                5
            : null;
        bluetoothManager.data.containsKey(kCurrentRegKey)
            ? _currentRegulation = _clampCurrentReg(int.tryParse(
                (bluetoothManager.data[kCurrentRegKey] ?? kCurrentRegDefault)
                    .toString()))
            : null;
      });
    } else {
      setState(() {
        _wstatus = turnOn;
        _fstatus = trueStatus;
        _wtemp = tempValue.toDouble();
        _actualTemp = actualTemp;
        _tempmap = tempMap;
        _offsetTemp = int.tryParse(offsetTemp) ?? 0;
        _manualmode = manualControl;
        _sparkSpeed = int.tryParse(sparkSpeed) ?? 64;
        _valvePulseTime = int.tryParse(valvePulseTime) ?? 5;
        _currentRegulation = _clampCurrentReg(int.tryParse(currentRegulation));
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    roomTempController.dispose();
    distanceOnController.dispose();
    distanceOffController.dispose();
    valvePulseTimeController.dispose();
    cicleController.dispose();
    timeController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    processValues();
    if (newGen) {
      subToWifiData();
      subToAppData();
      subToTempData();
    } else {
      updateWifiValues(toolsValues);
      subscribeToWifiStatus();
      printLog('Valor temp: $_wtemp');
      printLog('¿Encendido? $_fstatus');
      subscribeTrueStatus();
    }
  }

  //NEW GEN

  void subToWifiData() {
    final wifiSub =
        bluetoothManager.wifiDataUuid.onValueReceived.listen((List<int> data) {
      var map = deserialize(Uint8List.fromList(data));
      Map<String, dynamic> appMap = Map<String, dynamic>.from(map);
      printLog('Datos WiFi recibidos: $map');

      setState(() {
        bluetoothManager.data.addAll(appMap);
        if (appMap['wcs'] == true) {
          nameOfWifi = appMap['ssid'] ?? '';
          isWifiConnected = true;

          setState(() {
            textState = 'CONECTADO';
            statusColor = Colors.green;
            wifiIcon = Icons.wifi;
          });
        } else if (appMap['wcs'] == false) {
          isWifiConnected = false;

          setState(() {
            textState = 'DESCONECTADO';
            statusColor = Colors.red;
            wifiIcon = Icons.wifi_off;
          });

          if (appMap['wcs'] == false && atemp == true) {
            //If comes from subscription, parts[1] = reason of error.
            setState(() {
              wifiIcon = Icons.warning_amber_rounded;
              werror = true;
            });

            if (appMap['wifi_codes'] == 202 || appMap['wifi_codes'] == 15) {
              errorMessage = 'Contraseña incorrecta';
            } else if (appMap['wifi_codes'] == 201) {
              errorMessage = 'La red especificada no existe';
            } else if (appMap['wifi_codes'] == 1) {
              errorMessage = 'Error desconocido';
            } else {
              errorMessage = appMap['wifi_codes'].toString();
            }

            if (appMap['wifi_codes'] != null) {
              errorSintax = getWifiErrorSintax(appMap['wifi_codes']);
            }
          }
        }
      });
    });

    bluetoothManager.wifiDataUuid.setNotifyValue(true);

    bluetoothManager.device.cancelWhenDisconnected(wifiSub);
  }

  void subToAppData() {
    final appDataSub =
        bluetoothManager.appDataUuid.onValueReceived.listen((List<int> data) {
      var map = deserialize(Uint8List.fromList(data));
      Map<String, dynamic> appMap = Map<String, dynamic>.from(map);
      printLog('Datos App recibidos: $map');

      setState(() {
        appMap.containsKey('w_status')
            ? _wstatus = appMap['w_status'] ?? false
            : null;
        appMap.containsKey('f_status')
            ? _fstatus = appMap['f_status'] ?? false
            : null;

        appMap.containsKey('manual_mode')
            ? _manualmode = appMap['manual_mode'] ?? false
            : null;
      });
    });

    bluetoothManager.appDataUuid.setNotifyValue(true);

    bluetoothManager.device.cancelWhenDisconnected(appDataSub);
  }

  void subToTempData() {
    final tempDataSub = bluetoothManager.temperatureUuid.onValueReceived
        .listen((List<int> data) {
      var map = deserialize(Uint8List.fromList(data));
      Map<String, dynamic> appMap = Map<String, dynamic>.from(map);
      printLog('Datos Temperatura recibidos: $map');

      setState(() {
        appMap.containsKey('w_temp')
            ? _wtemp =
                double.tryParse((appMap['w_temp'] ?? 0).toString()) ?? 0.0
            : null;
        appMap.containsKey('actual_temp')
            ? _actualTemp = (appMap['actual_temp'] ?? '0').toString()
            : null;
        appMap.containsKey('temp_map')
            ? _tempmap = appMap['temp_map'] ?? false
            : null;
        appMap.containsKey('offset_temp')
            ? _offsetTemp =
                int.tryParse((appMap['offset_temp'] ?? 0).toString()) ?? 0
            : null;
      });
    });

    bluetoothManager.temperatureUuid.setNotifyValue(true);

    bluetoothManager.device.cancelWhenDisconnected(tempDataSub);
  }

  //OLD GEN

  void subscribeTrueStatus() async {
    printLog('Me subscribo a vars');
    await bluetoothManager.varsUuid.setNotifyValue(true);

    final trueStatusSub =
        bluetoothManager.varsUuid.onValueReceived.listen((List<int> status) {
      var parts = utf8.decode(status).split(':');
      // printLog(parts);
      setState(() {
        _fstatus = parts[0] == '1';
        _actualTemp = parts[1];
        _offsetTemp = int.tryParse(parts[2]) ?? -666;
      });
    });

    bluetoothManager.device.cancelWhenDisconnected(trueStatusSub);
  }

  void updateWifiValues(List<int> data) {
    var fun =
        utf8.decode(data); //Wifi status | wifi ssid | ble status | nickname
    fun = fun.replaceAll(RegExp(r'[^\x20-\x7E]'), '');
    // printLog(fun);
    var parts = fun.split(':');
    if (parts[0] == 'WCS_CONNECTED') {
      nameOfWifi = parts[1];
      isWifiConnected = true;
      // // printLog('sis $isWifiConnected');
      setState(() {
        textState = 'CONECTADO';
        statusColor = Colors.green;
        wifiIcon = Icons.wifi;
      });
    } else if (parts[0] == 'WCS_DISCONNECTED') {
      isWifiConnected = false;
      // // printLog('non $isWifiConnected');

      setState(() {
        textState = 'DESCONECTADO';
        statusColor = Colors.red;
        wifiIcon = Icons.wifi_off;
      });

      if (parts[0] == 'WCS_DISCONNECTED' && atemp == true) {
        //If comes from subscription, parts[1] = reason of error.
        setState(() {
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

    setState(() {});
  }

  void subscribeToWifiStatus() async {
    printLog('Se subscribio a wifi');
    await bluetoothManager.toolsUuid.setNotifyValue(true);

    final wifiSub =
        bluetoothManager.toolsUuid.onValueReceived.listen((List<int> status) {
      updateWifiValues(status);
    });

    bluetoothManager.device.cancelWhenDisconnected(wifiSub);
  }

  //BOTH GEN

  void sendTemperature(int temp) {
    if (newGen) {
      final map = {
        "w_temp": temp,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.temperatureUuid.write(messagePackData);
    } else {
      String data = '$pc[7]($temp)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void turnDeviceOn(bool on) {
    if (newGen) {
      final map = {
        "w_status": on,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.appDataUuid.write(messagePackData);
    } else {
      int fun = on ? 1 : 0;
      String data = '$pc[11]($fun)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void sendRoomTemperature(String temp) {
    if (newGen) {
      final map = {
        "temp_offset": int.parse(temp),
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.temperatureUuid.write(messagePackData);
    } else {
      String data = '$pc[8]($temp)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void startTempMap() {
    if (newGen) {
      final map = {
        "init_temp_map": true,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.temperatureUuid.write(messagePackData);
    } else {
      String data = '$pc[12](0)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void saveDataToCsv() async {
    List<List<dynamic>> rows = [
      [
        "Timestamp",
        "Temperatura",
        "Offset Temperatura",
      ]
    ];
    rows.addAll(recordedData);

    String csvData = const ListToCsvConverter().convert(rows);
    final directory = await getApplicationDocumentsDirectory();
    final pathOfTheFileToWrite = '${directory.path}/temp_data.csv';
    File file = File(pathOfTheFileToWrite);
    await file.writeAsString(csvData);

    await Share.shareXFiles([XFile(file.path)], text: 'CSV TEMPERATURA');
  }

  void sendSparkSpeed(int speed) {
    if (newGen) {
      final map = {
        "spark_speed": speed,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.appDataUuid.write(messagePackData);
    } else {
      String data = '$pc[17]($speed)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void sendValvePulseTime(String time) {
    if (newGen) {
      final map = {
        "valve_pulse_time": time,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.appDataUuid.write(messagePackData);
    } else {
      String data = '027000_IOT[18]($time)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  void sendOffsetEnabled(bool enabled) {
    if (newGen) {
      final map = {
        "offset_enabled": enabled,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.temperatureUuid.write(messagePackData);
    } else {
      String data = '$pc[19](${enabled ? 1 : 0})';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  int _clampCurrentReg(int? value) {
    if (value == null) return kCurrentRegDefault;
    return value.clamp(kCurrentRegMin, kCurrentRegMax).toInt();
  }

  void sendCurrentRegulation(int value) {
    if (newGen) {
      final map = {
        kCurrentRegKey: value,
      };
      List<int> messagePackData = serialize(map);
      bluetoothManager.appDataUuid.write(messagePackData);
    } else {
      String data = '$pc[$kCurrentRegToolsCmd]($value)';
      bluetoothManager.toolsUuid.write(data.codeUnits);
    }
  }

  //! VISUAL
  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = [
      //*- Página 1 TOOLS -*\\
      const ToolsPage(),
      if (accessLevel > 1) ...[
        //*- Página 2 PARAMS -*\\
        const ParamsTab(),
      ],

      //*- Página 3 CONTROL -*\\
      Scaffold(
        backgroundColor: color4,
        body: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    text: _wstatus
                        ? _fstatus
                            ? 'Calentando'
                            : 'Encendido'
                        : 'Apagado',
                    style: TextStyle(
                        color: _wstatus
                            ? _fstatus
                                ? Colors.amber[600]
                                : Colors.green
                            : Colors.red,
                        fontSize: 30),
                  ),
                ),
                const SizedBox(height: 30),
                if (canControl) ...[
                  Transform.scale(
                    scale: 3.0,
                    child: Switch(
                      activeThumbColor: color4,
                      activeTrackColor: color1,
                      inactiveThumbColor: color1,
                      inactiveTrackColor: color4,
                      value: _wstatus,
                      onChanged: (value) {
                        turnDeviceOn(value);
                        setState(() {
                          _wstatus = value;
                        });
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 50),
                buildText(
                    text:
                        'Temperatura de corte: ${_wtemp.round().toString()} °C'),
                if (canControl) ...[
                  SizedBox(
                    width: MediaQuery.of(context).size.width * 0.8,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 50.0,
                        valueIndicatorColor: color4,
                        thumbColor: color1,
                        activeTrackColor: color0,
                        inactiveTrackColor: color3,
                        thumbShape: IconThumbSlider(
                          iconData: _fstatus
                              ? pc == '027000_IOT'
                                  ? Icons.local_fire_department
                                  : Icons.flash_on_rounded
                              : Icons.check,
                          thumbRadius: 28,
                        ),
                      ),
                      child: Slider(
                        value: _wtemp,
                        onChanged: (value) {
                          setState(() {
                            _wtemp = value;
                          });
                        },
                        onChangeEnd: (value) {
                          printLog(value);
                          sendTemperature(value.round());
                        },
                        min: 0,
                        max: 40,
                      ),
                    ),
                  ),
                ],
                if (pc == '027000_IOT') ...[
                  if (canControl) ...[
                    const SizedBox(
                      height: 30,
                    ),
                    GestureDetector(
                      onLongPressStart: (LongPressStartDetails a) async {
                        setState(() {
                          ignite = true;
                        });
                        while (ignite) {
                          if (!ignite) break;
                          if (newGen) {
                            Map<String, dynamic> command = {"cdi": true};
                            List<int> messagePackData = serialize(command);
                            bluetoothManager.appDataUuid.write(messagePackData);
                            printLog(command.toString());
                          } else {
                            String data = '027000_IOT[15](1)';
                            bluetoothManager.toolsUuid.write(data.codeUnits);
                            printLog(data);
                          }
                          await Future.delayed(
                            const Duration(milliseconds: 500),
                          );
                        }
                      },
                      onLongPressEnd: (LongPressEndDetails a) {
                        setState(() {
                          ignite = false;
                        });
                        if (newGen) {
                          Map<String, dynamic> command = {"cdi": false};
                          List<int> messagePackData = serialize(command);
                          bluetoothManager.appDataUuid.write(messagePackData);
                          printLog(command.toString());
                        } else {
                          String data = '027000_IOT[15](0)';
                          bluetoothManager.toolsUuid.write(data.codeUnits);
                          printLog(data);
                        }
                      },
                      child: buildButton(onPressed: () {}, text: 'Chispero'),
                    ),
                  ],
                  const SizedBox(
                    height: 20,
                  ),
                  const Divider(
                    color: color3,
                    thickness: 2,
                  ),
                  buildText(text: '¿Este equipo tendrá chispero?'),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ChoiceChip(
                        label: const Text('SI tendrá chispero'),
                        selected: hasSpark,
                        onSelected: (sel) async {
                          setState(() => hasSpark = true);
                          await putHasSpark(pc, sn, true);
                          registerActivity(pc, sn,
                              "Se selecciono que el equipo posee chispero");
                        },
                        selectedColor: color1,
                        backgroundColor: color0,
                        labelStyle:
                            TextStyle(color: hasSpark ? color4 : color1),
                        checkmarkColor: color4,
                      ),
                      const SizedBox(width: 12),
                      ChoiceChip(
                        label: const Text('NO tendrá chispero'),
                        selected: !hasSpark,
                        onSelected: (sel) async {
                          setState(() => hasSpark = false);
                          await putHasSpark(pc, sn, false);
                          registerActivity(pc, sn,
                              "Se selecciono que el equipo NO posee un chispero");
                        },
                        selectedColor: color1,
                        backgroundColor: color0,
                        labelStyle:
                            TextStyle(color: !hasSpark ? color4 : color1),
                        checkmarkColor: color4,
                      ),
                    ],
                  ),
                  const SizedBox(
                    height: 10,
                  ),
                  const Divider(
                    color: color3,
                    thickness: 2,
                  ),
                  buildText(text: 'Velocidad del chispero: $_sparkSpeed'),
                  SizedBox(
                    width: MediaQuery.of(context).size.width * 0.8,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 30.0,
                        valueIndicatorColor: color4,
                        thumbColor: color1,
                        activeTrackColor: color0,
                        inactiveTrackColor: color3,
                      ),
                      child: Slider(
                        value: _sparkSpeed.toDouble(),
                        onChanged: (value) {
                          setState(() {
                            _sparkSpeed = value.round();
                          });
                        },
                        onChangeEnd: (value) {
                          printLog(value);
                          sendSparkSpeed(value.round());
                        },
                        min: 5,
                        max: 255,
                      ),
                    ),
                  ),
                ],
                if (!hasSensor) ...[
                  const Divider(
                    color: color3,
                    thickness: 2,
                  ),
                  const SizedBox(height: 30),
                  SizedBox(
                    width: 300,
                    child: !roomTempSended
                        ? buildTextField(
                            controller: roomTempController,
                            label: 'Introducir temperatura de la habitación',
                            hint: '',
                            keyboard: TextInputType.number,
                            onSubmitted: (value) {
                              registerActivity(pc, sn,
                                  'Se cambió la temperatura ambiente de $_actualTemp°C a $value°C');
                              sendRoomTemperature(value);
                              registerTemp(
                                pc,
                                sn,
                              );
                              showToast('Temperatura ambiente seteada');
                              setState(() {
                                roomTempSended = true;
                              });
                            },
                          )
                        : buildText(
                            text: '',
                            textSpans: [
                              TextSpan(
                                text:
                                    'La temperatura ambiente ya fue seteada\npor este legajo el dia \n$tempDate',
                                style: const TextStyle(
                                    color: color4, fontWeight: FontWeight.bold),
                              ),
                            ],
                            fontSize: 20.0,
                            textAlign: TextAlign.center,
                          ),
                  ),
                ],
                const Divider(
                  color: color3,
                  thickness: 2,
                ),
                const SizedBox(height: 30),
                buildText(
                  text: '',
                  textSpans: [
                    TextSpan(
                      text: 'Temperatura actual: $_actualTemp °C',
                      style: const TextStyle(
                        color: color4,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                  fontSize: 20.0,
                  textAlign: TextAlign.center,
                ),
                if (hasSensor) ...{
                  // const SizedBox(height: 10),
                  buildText(
                    text: '',
                    textSpans: [
                      TextSpan(
                        text: 'Offset temperatura: $_offsetTemp °C',
                        style: const TextStyle(
                          color: color4,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    fontSize: 20.0,
                    textAlign: TextAlign.center,
                  ),
                  buildText(
                    text: '',
                    textSpans: [
                      TextSpan(
                        text:
                            'Lectura sensor: ${(int.tryParse(_actualTemp) ?? 0) + _offsetTemp} °C',
                        style: const TextStyle(
                          color: color4,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    fontSize: 20.0,
                    textAlign: TextAlign.center,
                  ),
                },
                // const SizedBox(height: 20),
                const Divider(
                  color: color3,
                  thickness: 2,
                ),
                buildText(
                  text: 'Grabado de datos de temperatura:',
                  fontSize: 20.0,
                  textAlign: TextAlign.center,
                  fontWeight: FontWeight.bold,
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      recording = !recording;
                    });
                    if (!recording) {
                      recordTimer?.cancel();
                      saveDataToCsv();
                      recordedData.clear();
                    } else {
                      recordTimer = Timer.periodic(
                        const Duration(seconds: 1),
                        (Timer t) {
                          if (recording) {
                            recordedData.add(
                                [DateTime.now(), _actualTemp, _offsetTemp]);
                          }
                        },
                      );
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(20),
                    backgroundColor: color0,
                  ),
                  child: Icon(
                    recording ? Icons.pause : Icons.play_arrow,
                    size: 35,
                    color: color4,
                  ),
                ),
                const SizedBox(height: 20),
                if (factoryMode) ...[
                  if (!hasSensor) ...{
                    const Divider(
                      color: color3,
                      thickness: 2,
                    ),
                    buildText(
                      text: '',
                      textSpans: [
                        const TextSpan(
                          text: 'Mapeo de temperatura:\n',
                          style: TextStyle(
                              color: color4, fontWeight: FontWeight.bold),
                        ),
                        TextSpan(
                          text: _tempmap ? 'REALIZADO' : 'NO REALIZADO',
                          style: TextStyle(
                            color: _tempmap
                                ? Colors.green
                                : const Color.fromARGB(255, 32, 21, 20),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                      fontSize: 20.0,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    buildButton(
                      text: 'Iniciar mapeo temperatura',
                      onPressed: () {
                        registerActivity(pc, sn,
                            'Se inicio el mapeo de temperatura en el equipo');
                        startTempMap();
                        showToast('Iniciando mapeo de temperatura');
                      },
                    ),
                  },
                  const Divider(
                    color: color3,
                    thickness: 2,
                  ),
                  buildText(
                    text: '',
                    textSpans: [
                      const TextSpan(
                        text: 'Distancias de control: ',
                        style: TextStyle(
                          color: color4,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    fontSize: 20.0,
                    textAlign: TextAlign.center,
                  ),
                  buildTextField(
                    controller: distanceOnController,
                    label: 'Distancia de encendido:',
                    hint: '',
                    keyboard: TextInputType.number,
                    onSubmitted: (value) {
                      if (int.parse(value) <= 5000 &&
                          int.parse(value) >= 3000) {
                        registerActivity(
                            pc, sn, 'Se modifico la distancia de encendido');
                        putDistanceOn(pc, sn, value);
                      } else {
                        showToast('Parametros no permitidos');
                      }
                    },
                  ),
                  const SizedBox(
                    height: 10,
                  ),
                  buildTextField(
                    controller: distanceOffController,
                    label: 'Distancia de apagado:',
                    hint: '',
                    keyboard: TextInputType.number,
                    onSubmitted: (value) {
                      if (int.parse(value) <= 300 && int.parse(value) >= 100) {
                        registerActivity(
                            pc, sn, 'Se modifico la distancia de apagado');
                        putDistanceOff(pc, sn, value);
                      } else {
                        showToast('Parametros no permitidos');
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  const Divider(
                    color: color3,
                    thickness: 2,
                  ),
                  buildText(
                    text: '',
                    textSpans: [
                      const TextSpan(
                        text: 'Mono manual:',
                        style: TextStyle(
                          color: color4,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    fontSize: 20.0,
                    textAlign: TextAlign.center,
                  ),
                  buildButton(
                    text: _manualmode ? 'Desactivar' : 'Activar',
                    onPressed: () {
                      registerActivity(
                        pc,
                        sn,
                        'Se ${_manualmode ? 'desactivo' : 'activo'} el modo manual del equipo',
                      );
                      if (newGen) {
                        Map<String, dynamic> command = {
                          "manual_mode": !_manualmode,
                        };
                        List<int> messagePackData = serialize(command);
                        bluetoothManager.appDataUuid.write(messagePackData);
                        printLog(command.toString());
                      } else {
                        String data = '$pc[16](${_manualmode ? '0' : '1'})';
                        bluetoothManager.toolsUuid.write(data.codeUnits);
                      }
                      setState(() {
                        _wstatus = false;
                        _manualmode = !_manualmode;
                      });
                    },
                  ),
                ],
                const Divider(
                  color: color3,
                  thickness: 2,
                ),
                buildText(
                  text: 'Ciclador:',
                  fontSize: 20.0,
                  textAlign: TextAlign.center,
                  fontWeight: FontWeight.bold,
                ),
                buildButton(
                  text: 'Ciclado fijo',
                  onPressed: () {
                    registerActivity(pc, sn,
                        'Se mando el ciclado de la válvula de este equipo');
                    if (newGen) {
                      final map = {
                        'cycle': {'iter': 1000, 'delay': 1000}
                      };
                      List<int> messagePackData = serialize(map);
                      bluetoothManager.appDataUuid.write(messagePackData);
                    } else {
                      String data = '$pc[13](1000#1000)';
                      bluetoothManager.toolsUuid.write(data.codeUnits);
                    }
                  },
                ),
                const SizedBox(
                  height: 10,
                ),
                buildButton(
                  text: 'Configurar ciclado',
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (BuildContext context) {
                        return AlertDialog(
                          backgroundColor: color1,
                          title: const Center(
                            child: Text(
                              'Especificar parametros del ciclador:',
                              style: TextStyle(
                                color: color4,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 300,
                                child: TextField(
                                  style: const TextStyle(color: color4),
                                  controller: cicleController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Ingrese cantidad de ciclos',
                                    hintText: 'Certificación: 1000',
                                    labelStyle: TextStyle(color: color4),
                                    hintStyle: TextStyle(color: color4),
                                  ),
                                ),
                              ),
                              const SizedBox(
                                height: 20,
                              ),
                              SizedBox(
                                width: 300,
                                child: TextField(
                                  style: const TextStyle(color: color4),
                                  controller: timeController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Ingrese duración de los ciclos',
                                    hintText: 'Recomendado: 1000',
                                    suffixText: '(mS)',
                                    suffixStyle: TextStyle(
                                      color: color4,
                                    ),
                                    labelStyle: TextStyle(
                                      color: color4,
                                    ),
                                    hintStyle: TextStyle(
                                      color: color4,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          actions: [
                            TextButton(
                              onPressed: () {
                                Navigator.of(context).pop();
                              },
                              child: const Text(
                                'Cancelar',
                                style: TextStyle(
                                  color: color4,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                try {
                                  int cicle =
                                      int.parse(cicleController.text) * 2;
                                  registerActivity(pc, sn,
                                      'Se mando el ciclado de la válvula de este equipo\nMilisegundos: ${timeController.text}\nIteraciones:$cicle');
                                  if (newGen) {
                                    final map = {
                                      'cycle': {
                                        'iter': cicle,
                                        'delay': int.parse(timeController.text)
                                      }
                                    };
                                    List<int> messagePackData = serialize(map);
                                    bluetoothManager.appDataUuid
                                        .write(messagePackData);
                                  } else {
                                    String data =
                                        '$pc[13](${timeController.text.trim()}#$cicle)';
                                    bluetoothManager.toolsUuid
                                        .write(data.codeUnits);
                                  }
                                  navigatorKey.currentState!.pop();
                                } catch (e) {
                                  showToast(
                                      'Ingrese valores numéricos válidos');
                                }
                              },
                              child: const Text(
                                'Iniciar proceso',
                                style: TextStyle(color: color4),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
                const SizedBox(
                  height: 10,
                ),
                const Divider(
                  color: color3,
                  thickness: 2,
                ),
                const SizedBox(
                  height: 10,
                ),
                buildText(
                  text: 'Offset de temperatura:',
                  fontSize: 20.0,
                  textAlign: TextAlign.center,
                  fontWeight: FontWeight.bold,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Activado'),
                      selected: offsetEnabled,
                      onSelected: (sel) async {
                        setState(() => offsetEnabled = true);
                        sendOffsetEnabled(true);
                        registerActivity(
                            DeviceManager.getProductCode(deviceName),
                            DeviceManager.extractSerialNumber(deviceName),
                            "Se selecciono que el equipo SI posee un offset de temperatura");
                      },
                      selectedColor: color1,
                      backgroundColor: color0,
                      labelStyle:
                          TextStyle(color: offsetEnabled ? color4 : color1),
                      checkmarkColor: color4,
                    ),
                    const SizedBox(width: 12),
                    ChoiceChip(
                      label: const Text('Desactivado'),
                      selected: !offsetEnabled,
                      onSelected: (sel) async {
                        setState(() => offsetEnabled = false);
                        sendOffsetEnabled(false);
                        registerActivity(
                            DeviceManager.getProductCode(deviceName),
                            DeviceManager.extractSerialNumber(deviceName),
                            "Se selecciono que el equipo NO posee un offset de temperatura");
                      },
                      selectedColor: color1,
                      backgroundColor: color0,
                      labelStyle:
                          TextStyle(color: !offsetEnabled ? color4 : color1),
                      checkmarkColor: color4,
                    ),
                  ],
                ),
                const SizedBox(
                  height: 10,
                ),
                if (pc == '027000_IOT') ...[
                  const SizedBox(
                    height: 10,
                  ),
                  buildButton(
                    text: 'Configurar Apertura\nTemporizada',
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            title: const Center(
                              child: Text(
                                'Especificar parametros de la apertura temporizada:',
                                style: TextStyle(
                                    color: Colors.black,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 300,
                                  child: TextField(
                                    style: const TextStyle(color: Colors.black),
                                    controller: timedOpenningController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Ingrese cantidad de milisegundos',
                                      labelStyle:
                                          TextStyle(color: Colors.black),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(
                                onPressed: () {
                                  navigatorKey.currentState!.pop();
                                },
                                child: const Text('Cancelar'),
                              ),
                              TextButton(
                                onPressed: () {
                                  registerActivity(pc, sn,
                                      'Se mando el temporizado de apertura');
                                  if (newGen) {
                                    final map = {
                                      'timed_opening':
                                          int.parse(timeController.text)
                                    };
                                    List<int> messagePackData = serialize(map);
                                    bluetoothManager.appDataUuid
                                        .write(messagePackData);
                                  } else {
                                    String data =
                                        '$pc[14](${timeController.text.trim()})';
                                    bluetoothManager.toolsUuid
                                        .write(data.codeUnits);
                                  }
                                  navigatorKey.currentState!.pop();
                                },
                                child: const Text('Iniciar proceso'),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
                  if (accessLevel >= 3) ...[
                    const Divider(
                      color: color3,
                      thickness: 2,
                    ),
                    buildText(
                      text: 'Tiempo de pulso de válvula:\n$_valvePulseTime ms',
                      fontSize: 20.0,
                      textAlign: TextAlign.center,
                      fontWeight: FontWeight.bold,
                    ),
                    buildTextField(
                      controller: valvePulseTimeController,
                      label: 'Modificar tiempo de pulso de válvula (ms):',
                      hint: '',
                      keyboard: TextInputType.number,
                      onSubmitted: (value) {
                        try {
                          int val = int.parse(value);
                          if (val <= 0 || val > 65535) {
                            showToast('El valor debe estar entre 1 y 65535 ms');
                            return;
                          }
                        } catch (e) {
                          showToast('Ingrese un valor numérico válido');
                          return;
                        }
                        registerActivity(pc, sn,
                            'Se modifico el tiempo de pulso de válvula a $value ms');
                        sendValvePulseTime(value);
                      },
                    ),
                    if (Versioner.isPosterior(hardwareVersion, '260521B')) ...[
                      const SizedBox(
                        height: 10,
                      ),
                      const Divider(
                        color: color3,
                        thickness: 2,
                      ),
                      const SizedBox(
                        height: 10,
                      ),
                      if (!newGen &&
                          (supplyPresent.isNotEmpty ||
                              lowBattery.isNotEmpty)) ...[
                        buildText(
                          text: '',
                          textSpans: [
                            if (supplyPresent.isNotEmpty)
                              TextSpan(
                                text:
                                    'Fuente: ${supplyPresent == '1' ? 'PRESENTE' : 'AUSENTE'}\n',
                              ),
                            if (lowBattery.isNotEmpty)
                              TextSpan(
                                text:
                                    'Batería: ${lowBattery == '1' ? 'BAJA / INESTABLE' : 'OK'}',
                                style: TextStyle(
                                  color: lowBattery == '1'
                                      ? Colors.redAccent
                                      : null,
                                  fontWeight: lowBattery == '1'
                                      ? FontWeight.bold
                                      : null,
                                ),
                              ),
                          ],
                        ),
                      ],
                      buildText(
                          text:
                              'Regulación de corriente pico: $_currentRegulation'),
                      SizedBox(
                        width: MediaQuery.of(context).size.width * 0.8,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 30.0,
                            valueIndicatorColor: color4,
                            thumbColor: color1,
                            activeTrackColor: color0,
                            inactiveTrackColor: color3,
                          ),
                          child: Slider(
                            value: _currentRegulation.toDouble(),
                            onChanged: (value) {
                              setState(() {
                                _currentRegulation = value.round();
                              });
                            },
                            onChangeEnd: (value) {
                              registerActivity(pc, sn,
                                  'Se modificó la regulación de corriente a ${value.round()}');
                              sendCurrentRegulation(value.round());
                            },
                            min: kCurrentRegMin.toDouble(),
                            max: kCurrentRegMax.toDouble(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ],
                Padding(
                  padding: EdgeInsets.only(bottom: bottomBarHeight + 20),
                ),
              ],
            ),
          ),
        ),
      ),

      if (accessLevel > 1) ...[
        //*- Página 4 CREDENTIAL -*\\
        const CredsTab(),
      ],

      if (bluetoothManager.hasLoggerBle) ...[
        //*- Página LOGGER -*\\
        const LoggerBlePage(),
      ],

      if (bluetoothManager.hasResourceMonitor) ...[
        //*- Página RESOURCE MONITOR -*\\
        const ResourceMonitorPage(),
      ],

      //*- Página OTA SCHEDULE -*\\
      const OtaScheduleTab(),

      //*- Página 6 OTA -*\\
      const OtaTab(),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, A) {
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
        return;
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: color1,
          title: Text(
            deviceName,
            style: const TextStyle(
              color: color4,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          leading: IconButton(
            icon: const Icon(
              Icons.arrow_back_ios_new,
            ),
            color: color4,
            onPressed: () {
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
                            style: TextStyle(
                              color: color4,
                            ),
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
              return;
            },
          ),
          actions: [
            IconButton(
              icon: Icon(
                wifiIcon,
                color: color4,
              ),
              onPressed: () {
                wifiText(context);
              },
            ),
          ],
        ),
        backgroundColor: color4,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            PageView(
              controller: _pageController,
              onPageChanged: (index) {
                setState(() {
                  _selectedIndex = index;
                });
              },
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
