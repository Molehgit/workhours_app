import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'dart:convert';

// ---------------------------------------------------------------------------
// 1. DATA MODEL
// ---------------------------------------------------------------------------

class WorkEntry {
  String id;
  DateTime date;
  int startMinutes; // Minutes from midnight (e.g., 9:00 AM = 540)
  int endMinutes;
  int breakMinutes;

  WorkEntry({
    required this.id,
    required this.date,
    required this.startMinutes,
    required this.endMinutes,
    required this.breakMinutes,
  });

  // Calculate total work hours in minutes
  int get workedMinutes {
    int duration = endMinutes - startMinutes;
    if (duration < 0) duration += 24 * 60; // Handle overnight shifts simply
    return (duration - breakMinutes).clamp(0, duration);
  }

  bool get isWeekend {
    // 6 = Saturday, 7 = Sunday
    return date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date.toIso8601String(),
      'start': startMinutes,
      'end': endMinutes,
      'break': breakMinutes,
    };
  }

  factory WorkEntry.fromJson(Map<String, dynamic> json) {
    return WorkEntry(
      id: json['id'],
      date: DateTime.parse(json['date']),
      startMinutes: json['start'],
      endMinutes: json['end'],
      breakMinutes: json['break'],
    );
  }
}

// ---------------------------------------------------------------------------
// 2. STATE MANAGEMENT & DATABASE LOGIC
// ---------------------------------------------------------------------------

class WorkProvider with ChangeNotifier {
  List<WorkEntry> _entries = [];
  bool _isLoading = true;

  List<WorkEntry> get entries => _entries;
  bool get isLoading => _isLoading;

  WorkProvider() {
    _loadData();
  }

  // Load from SharedPreferences
  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final String? data = prefs.getString('work_entries');
    if (data != null) {
      final List<dynamic> jsonList = jsonDecode(data);
      _entries = jsonList.map((e) => WorkEntry.fromJson(e)).toList();
      // Sort by date descending
      _entries.sort((a, b) => b.date.compareTo(a.date));
    }
    _isLoading = false;
    notifyListeners();
  }

  // Save to SharedPreferences
  Future<void> _saveData() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonList = _entries.map((e) => e.toJson()).toList();
    await prefs.setString('work_entries', jsonEncode(jsonList));
  }

  // Add or Update Entry
  Future<void> addEntry(WorkEntry entry) async {
    // Check if entry for this date exists, update if so
    int index = _entries.indexWhere((e) => 
        e.date.year == entry.date.year && 
        e.date.month == entry.date.month && 
        e.date.day == entry.date.day);
    
    if (index != -1) {
      _entries[index] = entry;
    } else {
      _entries.add(entry);
    }
    
    _entries.sort((a, b) => b.date.compareTo(a.date));
    await _saveData();
    notifyListeners();
  }

  Future<void> deleteEntry(String id) async {
    _entries.removeWhere((e) => e.id == id);
    await _saveData();
    notifyListeners();
  }

  // -----------------------------------------------------------------------
  // CALCULATION LOGIC
  // -----------------------------------------------------------------------

  // Get Monday of the week for a given date (Week starts on Monday)
  DateTime getWeekStart(DateTime date) {
    return date.subtract(Duration(days: date.weekday - 1));
  }

  double getTotalMinutesInRange(DateTime start, DateTime end) {
    // Normalize times to start of day for comparison
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day, 23, 59, 59);

    double total = 0;
    for (var entry in _entries) {
      // Normalize entry date
      final entryDate = DateTime(entry.date.year, entry.date.month, entry.date.day);
      if (!entryDate.isBefore(s) && !entryDate.isAfter(e)) {
        total += entry.workedMinutes;
      }
    }
    return total;
  }

  double getWeeklyTotal() {
    final now = DateTime.now();
    final weekStart = getWeekStart(now);
    final weekEnd = weekStart.add(const Duration(days: 6, hours: 23, minutes: 59));
    return getTotalMinutesInRange(weekStart, weekEnd);
  }

  double getMonthlyTotal() {
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);
    final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
    return getTotalMinutesInRange(monthStart, monthEnd);
  }
}

// ---------------------------------------------------------------------------
// 3. UI - MAIN APP
// ---------------------------------------------------------------------------

void main() {
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => WorkProvider()),
      ],
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: HomeScreen(),
      ),
    ),
  );
}


class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;

  final List<Widget> _pages = [
    const DailyLogScreen(),
    const StatisticsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Work Hours Tracker'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: _pages[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: (index) => setState(() => _selectedIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.calendar_today), label: 'Log'),
          BottomNavigationBarItem(icon: Icon(Icons.bar_chart), label: 'Stats'),
        ],
      ),
      floatingActionButton: _selectedIndex == 0
          ? FloatingActionButton(
              onPressed: () => _showEntryDialog(context, null),
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  void _showEntryDialog(BuildContext context, WorkEntry? existingEntry) {
    showDialog(
      context: context,
      builder: (ctx) => EntryDialog(entry: existingEntry),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. UI - DAILY LOG SCREEN
// ---------------------------------------------------------------------------

class DailyLogScreen extends StatelessWidget {
  const DailyLogScreen({super.key});

  String _formatMinutes(int minutes) {
    int h = minutes ~/ 60;
    int m = minutes % 60;
    return "${h}h ${m}m";
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<WorkProvider>(
      builder: (context, provider, child) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }

        if (provider.entries.isEmpty) {
          return const Center(child: Text("No entries yet. Tap + to add."));
        }

        return ListView.builder(
          itemCount: provider.entries.length,
          itemBuilder: (ctx, index) {
            final entry = provider.entries[index];
            final isWeekend = entry.isWeekend;

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              color: isWeekend ? Colors.red.shade50 : Colors.white,
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: isWeekend ? Colors.red : Colors.green,
                  child: Text(
                    "${entry.date.day}",
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                title: Text(
                  DateFormat('EEEE, MMM d').format(entry.date),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isWeekend ? Colors.red.shade700 : Colors.black,
                  ),
                ),
                subtitle: Text(
                  "${_minutesToTime(entry.startMinutes)} - ${_minutesToTime(entry.endMinutes)} (Break: ${entry.breakMinutes}m)",
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatMinutes(entry.workedMinutes),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.blue,
                      ),
                    ),
                    if (isWeekend)
                      const Text(
                        "Weekend",
                        style: TextStyle(fontSize: 10, color: Colors.red),
                      ),
                  ],
                ),
                onTap: () => _showEntryDialog(context, entry),
                onLongPress: () {
                  provider.deleteEntry(entry.id);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("Entry deleted")),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  String _minutesToTime(int minutes) {
    int h = (minutes ~/ 60) % 24;
    int m = minutes % 60;
    return "${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}";
  }

  void _showEntryDialog(BuildContext context, WorkEntry? entry) {
    showDialog(
      context: context,
      builder: (ctx) => EntryDialog(entry: entry),
    );
  }
}

// ---------------------------------------------------------------------------
// 5. UI - ENTRY DIALOG (INPUT)
// ---------------------------------------------------------------------------

class EntryDialog extends StatefulWidget {
  final WorkEntry? entry;
  const EntryDialog({super.key, this.entry});

  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  late DateTime _selectedDate;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  late TextEditingController _breakController;

  @override
  void initState() {
    super.initState();
    if (widget.entry != null) {
      _selectedDate = widget.entry!.date;
      _startTime = TimeOfDay(hour: widget.entry!.startMinutes ~/ 60, minute: widget.entry!.startMinutes % 60);
      _endTime = TimeOfDay(hour: widget.entry!.endMinutes ~/ 60, minute: widget.entry!.endMinutes % 60);
      _breakController = TextEditingController(text: widget.entry!.breakMinutes.toString());
    } else {
      _selectedDate = DateTime.now();
      _startTime = const TimeOfDay(hour: 9, minute: 0);
      _endTime = const TimeOfDay(hour: 17, minute: 0);
      _breakController = TextEditingController(text: "60");
    }
  }

  int _calculatePreview() {
    int start = _startTime.hour * 60 + _startTime.minute;
    int end = _endTime.hour * 60 + _endTime.minute;
    int duration = end - start;
    if (duration < 0) duration += 24 * 60;
    int breakTime = int.tryParse(_breakController.text) ?? 0;
    return (duration - breakTime).clamp(0, duration);
  }

  String _formatPreview(int minutes) {
    int h = minutes ~/ 60;
    int m = minutes % 60;
    return "$h h $m m";
  }

  @override
  Widget build(BuildContext context) {
    final previewMinutes = _calculatePreview();

    return AlertDialog(
      title: Text(widget.entry == null ? "Add Work Day" : "Edit Work Day"),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.calendar_today),
              title: Text(DateFormat('yyyy-MM-dd').format(_selectedDate)),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _selectedDate,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2030),
                );
                if (picked != null) setState(() => _selectedDate = picked);
              },
            ),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    leading: const Icon(Icons.access_time),
                    title: const Text("Start"),
                    subtitle: Text(_startTime.format(context)),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: _startTime,
                      );
                      if (picked != null) setState(() => _startTime = picked);
                    },
                  ),
                ),
                Expanded(
                  child: ListTile(
                    leading: const Icon(Icons.access_time),
                    title: const Text("End"),
                    subtitle: Text(_endTime.format(context)),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: _endTime,
                      );
                      if (picked != null) setState(() => _endTime = picked);
                    },
                  ),
                ),
              ],
            ),
            TextField(
              controller: _breakController,
              decoration: const InputDecoration(
                labelText: "Break Time (minutes)",
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}), // Trigger preview update
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text("Total Work:", style: TextStyle(fontWeight: FontWeight.bold)),
                  Text(_formatPreview(previewMinutes), style: const TextStyle(fontSize: 18, color: Colors.blue)),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          onPressed: () {
            final entry = WorkEntry(
              id: widget.entry?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
              date: _selectedDate,
              startMinutes: _startTime.hour * 60 + _startTime.minute,
              endMinutes: _endTime.hour * 60 + _endTime.minute,
              breakMinutes: int.tryParse(_breakController.text) ?? 0,
            );
            Provider.of<WorkProvider>(context, listen: false).addEntry(entry);
            Navigator.pop(context);
          },
          child: const Text("Save"),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 6. UI - STATISTICS SCREEN
// ---------------------------------------------------------------------------

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  DateTime _rangeStart = DateTime.now();
  DateTime _rangeEnd = DateTime.now();

  String _formatHours(double minutes) {
    double hours = minutes / 60;
    return "${hours.toStringAsFixed(1)} Hours";
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<WorkProvider>(
      builder: (context, provider, child) {
        final weeklyMins = provider.getWeeklyTotal();
        final monthlyMins = provider.getMonthlyTotal();
        final rangeMins = provider.getTotalMinutesInRange(_rangeStart, _rangeEnd);

        return Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("Overview", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _StatCard("This Week", _formatHours(weeklyMins), Colors.blue)),
                  const SizedBox(width: 10),
                  Expanded(child: _StatCard("This Month", _formatHours(monthlyMins), Colors.green)),
                ],
              ),
              const SizedBox(height: 30),
              const Text("Custom Range", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.date_range),
                      label: Text(DateFormat('MMM d').format(_rangeStart)),
                      onPressed: () async {
                        final d = await showDatePicker(context: context, initialDate: _rangeStart, firstDate: DateTime(2020), lastDate: DateTime(2030));
                        if (d != null) setState(() => _rangeStart = d);
                      },
                    ),
                  ),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text("to")),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.date_range),
                      label: Text(DateFormat('MMM d').format(_rangeEnd)),
                      onPressed: () async {
                        final d = await showDatePicker(context: context, initialDate: _rangeEnd, firstDate: DateTime(2020), lastDate: DateTime(2030));
                        if (d != null) setState(() => _rangeEnd = d);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  children: [
                    const Text("Total Worked", style: TextStyle(color: Colors.grey)),
                    Text(_formatHours(rangeMins), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: Colors.black87)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _StatCard(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10), border: Border.all(color: color)),
      child: Column(
        children: [
          Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          const SizedBox(height: 5),
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}