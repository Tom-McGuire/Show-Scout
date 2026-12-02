import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/core/theme/app_theme.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/main.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

void main() {
  late SharedDeviceDatabase db;

  setUp(() async {
    AppTheme.isDark = true;
    db = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
    await db.init(dbPath: ':memory:');
  });

  tearDown(() {
    db.close();
  });

  testWidgets('renders 5-tier desktop UI, launches Demo rig, and switches views', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final vm = MonitorViewModel(
      repository: MonitorRepository(database: db),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    await tester.pumpWidget(ShowScoutApp(viewModel: vm, database: db));
    await tester.pump();

    // Tier 1 Brand & Empty State
    expect(find.text('SHOW SCOUT'), findsOneWidget);
    expect(find.text('No Switches Monitored Yet'), findsOneWidget);

    // Launch Demo Rig via standardized "Load Demo" button
    await tester.tap(find.text('Load Demo'));
    await tester.pump();

    expect(find.text('FOH Core Switch'), findsOneWidget);
    expect(find.text('Stage Left Rack'), findsOneWidget);
    expect(find.text('STP ROOT'), findsOneWidget);
    expect(find.text('IGMP QUERIER'), findsOneWidget);

    // Inspect DEVICE LOG tab on FOH Core Port 1 (auto-selected on Demo launch)
    await tester.tap(find.textContaining('DEVICE LOG'));
    await tester.pump();
    expect(find.textContaining('Cue 42.5 GO executed'), findsOneWidget);

    // Inspect SWITCH SYSLOG FEED tab on Stage Left Rack
    await tester.tap(find.text('Stage Left Rack'));
    await tester.pump();
    await tester.tap(find.text('SWITCH SYSLOG FEED'));
    await tester.pump();
    expect(find.textContaining('Intermittent Cable'), findsWidgets);

    // Lock Show Baseline, inject a Link Drop fault, and inspect BASELINE DIFF
    await tester.tap(find.text('Lock Baseline'));
    await tester.pump();
    expect(find.text('Locked (0 Drift)'), findsOneWidget);

    await tester.tap(find.text('Link Drop (SL Stagebox)'));
    await tester.pump();
    expect(find.text('Locked (1 Drift)'), findsOneWidget);

    await tester.tap(find.text('BASELINE DIFF'));
    await tester.pump();
    expect(find.text('LINK LOST'), findsOneWidget);

    // Launch Guided Tour Overlay and step through Skip Tour
    await tester.tap(find.text('Tour'));
    await tester.pump();
    expect(find.textContaining('SHOW SCOUT WALKTHROUGH'), findsOneWidget);
    await tester.tap(find.text('Skip Tour'));
    await tester.pump();

    // Switch to Active Alerts & Timeline view
    await tester.tap(find.text('Active Alerts & Timeline'));
    await tester.pump();
    expect(find.textContaining('Likely Show Impact:'), findsWidgets);
    expect(find.textContaining('What to Check:'), findsWidgets);

    // Switch to Connected Devices Table view and rename a device end-to-end
    await tester.tap(find.text('Connected Devices Table'));
    await tester.pump();
    expect(find.text('FOH ETC Eos Apex'), findsWidgets);

    await tester.tap(find.byTooltip('Rename Device (Syncs Across Suite)').first);
    await tester.pumpAndSettle();
    expect(find.text('Rename Device'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'FOH ETC Eos Apex'),
      'Primary Eos Console',
    );
    await tester.tap(find.text('Save Name'));
    await tester.pumpAndSettle();
    expect(find.text('Primary Eos Console'), findsWidgets);

    // Open User Manual Dialog via ? button
    await tester.tap(find.byTooltip('User Manual'));
    await tester.pumpAndSettle();
    expect(find.textContaining('User Manual'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Open Switch Setup Guide Dialog
    await tester.tap(find.byTooltip('Switch Setup Guide'));
    await tester.pumpAndSettle();
    expect(find.text('Switch SNMPv2c Setup Guide (Read-Only)'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Open Add Switch Dialog
    await tester.tap(find.text('Add Switch'));
    await tester.pumpAndSettle();
    expect(find.text('Add Switch / Discover on Management VLAN'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Exit Demo auto-clears
    await tester.tap(find.text('Exit Demo'));
    await tester.pump();
    expect(find.text('No Switches Monitored Yet'), findsOneWidget);
  });

  testWidgets('syncs Dark and Light Mode live from SharedDeviceDatabase', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final vm = MonitorViewModel(
      repository: MonitorRepository(database: db),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    await tester.pumpWidget(ShowScoutApp(viewModel: vm, database: db));
    await tester.pump();
    expect(AppTheme.isDark, isTrue);

    await db.setThemeMode('light');
    await tester.pumpAndSettle();
    expect(AppTheme.isDark, isFalse);

    await db.setThemeMode('dark');
    await tester.pumpAndSettle();
    expect(AppTheme.isDark, isTrue);
  });
}
