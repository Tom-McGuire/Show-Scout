import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 3 — 44px Filter & View Switcher Bar.
class FilterToolbar extends StatefulWidget {
  const FilterToolbar({super.key, required this.vm});

  final MonitorViewModel vm;

  @override
  State<FilterToolbar> createState() => _FilterToolbarState();
}

class _FilterToolbarState extends State<FilterToolbar> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _viewTab(
                    label: 'Rack Faceplate Grid',
                    icon: Icons.dns_outlined,
                    selected: vm.viewMode == MonitorViewMode.faceplateGrid,
                    badgeCount: vm.switches.length,
                    onTap: () => vm.setViewMode(MonitorViewMode.faceplateGrid),
                  ),
                  const SizedBox(width: 6),
                  _viewTab(
                    label: 'Active Alerts & Timeline',
                    icon: Icons.notifications_active_outlined,
                    selected: vm.viewMode == MonitorViewMode.alertsTimeline,
                    badgeCount: vm.alerts.length,
                    badgeColor: vm.criticalAlertCount > 0
                        ? AppTheme.error
                        : (vm.warningAlertCount > 0 ? AppTheme.warning : null),
                    onTap: () => vm.setViewMode(MonitorViewMode.alertsTimeline),
                  ),
                  const SizedBox(width: 6),
                  _viewTab(
                    label: 'Connected Devices Table',
                    icon: Icons.table_rows_outlined,
                    selected: vm.viewMode == MonitorViewMode.connectedDevices,
                    badgeCount: vm.filteredConnectedDevices.length,
                    onTap: () =>
                        vm.setViewMode(MonitorViewMode.connectedDevices),
                  ),
                  const SizedBox(width: 12),
                  Container(width: 1, height: 22, color: AppTheme.border),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(
                      'All Switches',
                      style: TextStyle(
                        fontSize: 11,
                        color: !vm.onlyIssuesFilter
                            ? Colors.white
                            : AppTheme.textSecondary,
                      ),
                    ),
                    selected: !vm.onlyIssuesFilter,
                    selectedColor: AppTheme.accent,
                    backgroundColor: AppTheme.surface,
                    side: BorderSide(color: AppTheme.border),
                    onSelected: (_) => vm.setOnlyIssuesFilter(false),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(
                      'Errors / Warnings Only',
                      style: TextStyle(
                        fontSize: 11,
                        color: vm.onlyIssuesFilter
                            ? Colors.white
                            : AppTheme.textSecondary,
                      ),
                    ),
                    selected: vm.onlyIssuesFilter,
                    selectedColor: AppTheme.warning,
                    backgroundColor: AppTheme.surface,
                    side: BorderSide(color: AppTheme.border),
                    onSelected: (_) => vm.setOnlyIssuesFilter(true),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 240,
            height: 30,
            child: TextField(
              controller: _searchController,
              style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search device, MAC, IP, or VLAN...',
                hintStyle: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                prefixIcon: Icon(
                  Icons.search,
                  size: 15,
                  color: AppTheme.textMuted,
                ),
                suffixIcon: vm.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.close,
                          size: 14,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          vm.setSearchQuery('');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
              ),
              onChanged: vm.setSearchQuery,
            ),
          ),
        ],
      ),
    );
  }

  Widget _viewTab({
    required String label,
    required IconData icon,
    required bool selected,
    required int badgeCount,
    Color? badgeColor,
    required VoidCallback onTap,
  }) {
    final fg = selected ? AppTheme.accent : AppTheme.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accent.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.5)
                : AppTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? AppTheme.textPrimary : AppTheme.textSecondary,
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: (badgeColor ?? AppTheme.accent).withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$badgeCount',
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: badgeColor ?? AppTheme.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
