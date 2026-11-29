import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

final FlutterLocalNotificationsPlugin notificationsPlugin =
    FlutterLocalNotificationsPlugin();
final FlutterTts flutterTts = FlutterTts();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();

  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidInit);
  await notificationsPlugin.initialize(
    initSettings,
    onDidReceiveNotificationResponse: (details) async {
      if (details.payload != null && details.payload!.isNotEmpty) {
        await speakAnnouncement(details.payload!);
      }
    },
  );

  runApp(const AnchorFlowApp());
}

Future<void> speakAnnouncement(String text) async {
  await flutterTts.setLanguage('en-US');
  await flutterTts.setSpeechRate(0.92);
  await flutterTts.speak(text);
}

String pickAutoEmoji(String title) {
  final t = title.toLowerCase();
  if (t.contains('wake') || t.contains('morning')) return '🌅';
  if (t.contains('gym') || t.contains('workout') || t.contains('run')) return '💪';
  if (t.contains('study') || t.contains('matlab') || t.contains('exam') || t.contains('class')) return '📚';
  if (t.contains('code') || t.contains('app') || t.contains('project')) return '💻';
  if (t.contains('water') || t.contains('coffee') || t.contains('tea')) return '☕';
  if (t.contains('food') || t.contains('lunch') || t.contains('dinner')) return '🍽️';
  if (t.contains('sleep') || t.contains('night') || t.contains('rest')) return '😴';
  return '⏰';
}

enum AlertMode { loud, gentle, silent }

class RoutineItem {
  final int id;
  final String title;
  final int hour;
  final int minute;
  final String emoji;
  final AlertMode mode;
  final bool voiceEnabled;

  RoutineItem({
    required this.id,
    required this.title,
    required this.hour,
    required this.minute,
    required this.emoji,
    required this.mode,
    required this.voiceEnabled,
  });

  String get formattedTime {
    final h = hour % 12 == 0 ? 12 : hour % 12;
    final m = minute.toString().padLeft(2, '0');
    final period = hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $period';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'hour': hour,
        'minute': minute,
        'emoji': emoji,
        'mode': mode.index,
        'voiceEnabled': voiceEnabled,
      };

  factory RoutineItem.fromJson(Map<String, dynamic> json) => RoutineItem(
        id: json['id'],
        title: json['title'],
        hour: json['hour'],
        minute: json['minute'],
        emoji: json['emoji'],
        mode: AlertMode.values[json['mode']],
        voiceEnabled: json['voiceEnabled'],
      );
}

class AnchorFlowApp extends StatelessWidget {
  const AnchorFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AnchorFlow',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B4332),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const RoutineHomeScreen(),
    );
  }
}

class RoutineHomeScreen extends StatefulWidget {
  const RoutineHomeScreen({super.key});

  @override
  State<RoutineHomeScreen> createState() => _RoutineHomeScreenState();
}

class _RoutineHomeScreenState extends State<RoutineHomeScreen> {
  List<RoutineItem> _routines = [];
  bool _showRulesOnStartup = true;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    final androidPlugin = notificationsPlugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();
    await androidPlugin?.requestExactAlarmsPermission();

    final prefs = await SharedPreferences.getInstance();
    _showRulesOnStartup = prefs.getBool('show_rules') ?? true;
    final saved = prefs.getStringList('routines');

    if (saved != null && saved.isNotEmpty) {
      setState(() {
        _routines = saved.map((e) => RoutineItem.fromJson(jsonDecode(e))).toList();
      });
    } else {
      _routines = [
        RoutineItem(
          id: 1,
          title: 'Morning Wake-up & Fresh Prep',
          hour: 6,
          minute: 30,
          emoji: '🌅',
          mode: AlertMode.loud,
          voiceEnabled: true,
        ),
        RoutineItem(
          id: 2,
          title: 'MATLAB & Core Study Slot',
          hour: 18,
          minute: 0,
          emoji: '📚',
          mode: AlertMode.gentle,
          voiceEnabled: true,
        ),
        RoutineItem(
          id: 3,
          title: 'Night Wind-down & Sleep',
          hour: 22,
          minute: 30,
          emoji: '😴',
          mode: AlertMode.silent,
          voiceEnabled: false,
        ),
      ];
      await _saveAndScheduleAll();
      setState(() {});
    }

    if (_showRulesOnStartup && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openRulesManual());
    }
  }

  Future<void> _saveAndScheduleAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'routines',
      _routines.map((e) => jsonEncode(e.toJson())).toList(),
    );
    await notificationsPlugin.cancelAll();
    for (final item in _routines) {
      await _scheduleDailyAlert(item);
    }
  }

  Future<void> _scheduleDailyAlert(RoutineItem item) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      item.hour,
      item.minute,
    );
    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    final isLoud = item.mode == AlertMode.loud;
    final isSilent = item.mode == AlertMode.silent;

    final androidDetails = AndroidNotificationDetails(
      isLoud ? 'anchor_loud_channel' : (isSilent ? 'anchor_silent_channel' : 'anchor_gentle_channel'),
      isLoud ? 'Loud Anchor Alarms' : (isSilent ? 'Silent Routine Anchors' : 'Gentle Nudges'),
      importance: isLoud ? Importance.max : (isSilent ? Importance.low : Importance.defaultImportance),
      priority: isLoud ? Priority.high : Priority.defaultPriority,
      playSound: !isSilent,
      enableVibration: !isSilent,
    );

    final voiceLine = item.voiceEnabled
        ? "It's ${item.formattedTime}. Time for ${item.title}"
        : '';

    await notificationsPlugin.zonedSchedule(
      item.id,
      '${item.emoji} ${item.title}',
      'Scheduled at ${item.formattedTime}',
      scheduled,
      NotificationDetails(android: androidDetails),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: voiceLine,
    );
  }

  void _openRulesManual() {
    showDialog(
      context: context,
      builder: (ctx) {
        bool localCheck = _showRulesOnStartup;
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              title: const Text('📜 Rules & Setup Manual'),
              content: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Golden Rules:', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    const Text('• 2–3 Loud Alarms Rule: Keep loud alarms only for wake-up & key anchors.'),
                    const Text('• Gentle Nudges: Use soft chimes for study/work so you stay stress-free.'),
                    const Text('• Voice Assist: Toggle voice ON when hands-free reminders help.'),
                    const Divider(height: 24),
                    const Text('How to Set Up:', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    const Text('1. Tap "+ Add Routine" and type your activity (auto-picks emoji).'),
                    const Text('2. Pick Loud Alarm, Gentle Nudge, or Silent mode.'),
                    const Text('3. Tap "Test 🔊" on any card to preview the voice announcement.'),
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: localCheck,
                      title: const Text('Show manual on startup'),
                      onChanged: (val) async {
                        final v = val ?? true;
                        setModalState(() => localCheck = v);
                        setState(() => _showRulesOnStartup = v);
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool('show_rules', v);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Got It'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openAddSheet() {
    final titleCtrl = TextEditingController();
    TimeOfDay selectedTime = TimeOfDay.now();
    String selectedEmoji = '⏰';
    AlertMode selectedMode = AlertMode.gentle;
    bool voiceEnabled = true;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('New Daily Routine', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(selectedEmoji, style: const TextStyle(fontSize: 26)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: titleCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Activity Title (e.g., Gym, Study, Sleep)',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (val) {
                            setSheetState(() {
                              selectedEmoji = pickAutoEmoji(val);
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Alert Time'),
                    trailing: OutlinedButton(
                      onPressed: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: selectedTime,
                        );
                        if (picked != null) {
                          setSheetState(() => selectedTime = picked);
                        }
                      },
                      child: Text(selectedTime.format(context)),
                    ),
                  ),
                  const Text('Alert Intensity', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SegmentedButton<AlertMode>(
                    segments: const [
                      ButtonSegment(value: AlertMode.loud, label: Text('🔔 Loud')),
                      ButtonSegment(value: AlertMode.gentle, label: Text('📳 Gentle')),
                      ButtonSegment(value: AlertMode.silent, label: Text('🤫 Silent')),
                    ],
                    selected: {selectedMode},
                    onSelectionChanged: (set) => setSheetState(() => selectedMode = set.first),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Voice Announcement'),
                    subtitle: const Text('Speaks routine title aloud when triggered'),
                    value: voiceEnabled,
                    onChanged: (val) => setSheetState(() => voiceEnabled = val),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        if (titleCtrl.text.trim().isEmpty) return;
                        final newItem = RoutineItem(
                          id: DateTime.now().millisecondsSinceEpoch % 100000,
                          title: titleCtrl.text.trim(),
                          hour: selectedTime.hour,
                          minute: selectedTime.minute,
                          emoji: selectedEmoji,
                          mode: selectedMode,
                          voiceEnabled: voiceEnabled,
                        );
                        setState(() => _routines.add(newItem));
                        await _saveAndScheduleAll();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: const Text('Save Daily Routine'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AnchorFlow'),
        actions: [
          IconButton(
            tooltip: 'Rules & Setup Manual',
            icon: const Icon(Icons.help_outline),
            onPressed: _openRulesManual,
          ),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: _routines.length,
        itemBuilder: (context, index) {
          final item = _routines[index];
          final modeLabel = item.mode == AlertMode.loud
              ? '🔔 Loud Alarm'
              : (item.mode == AlertMode.gentle ? '📳 Gentle Nudge' : '🤫 Silent');

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              leading: Text(item.emoji, style: const TextStyle(fontSize: 30)),
              title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('${item.formattedTime}  •  $modeLabel${item.voiceEnabled ? "  •  🗣️ Voice" : ""}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Test Voice & Alert',
                    icon: const Icon(Icons.volume_up),
                    onPressed: () {
                      speakAnnouncement("It's ${item.formattedTime}. Time for ${item.title}");
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('${item.emoji} Preview: ${item.title}')),
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      setState(() => _routines.removeAt(index));
                      await _saveAndScheduleAll();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAddSheet,
        icon: const Icon(Icons.add),
        label: const Text('Add Routine'),
      ),
    );
  }
}
