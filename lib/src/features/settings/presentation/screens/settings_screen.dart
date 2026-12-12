import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../../../../config/routes_manager.dart';
import '../../../../container_injector.dart' show sl;
import '../../../../core/helpers/dir_helper.dart';
import '../../../../core/providers/language_provider.dart';
import '../../../../core/services/app_settings_service.dart';
import '../../../../core/services/language_service.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/premium_service.dart';
import '../../../../core/services/update_service.dart';
import '../../../../core/utils/app_colors.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/widgets/premium_dialog.dart';
import '../../../../core/widgets/update_dialog.dart';
import '../../../social_videos_downloader/presentation/bloc/downloader_bloc/downloader_bloc.dart';
import '../../../social_videos_downloader/presentation/bloc/theme_bloc/theme_bloc.dart';
import '../../../social_videos_downloader/presentation/bloc/theme_bloc/theme_event.dart';
import '../../data/settings_storage_helper.dart';

class SettingsScreen extends StatefulWidget {
  final PremiumService? premiumService;
  final UpdateService? updateService;
  final Future<StorageUsageSummary> Function()? loadStorageUsage;
  final Future<int> Function()? clearCache;
  final Future<ServerHealthResult> Function()? checkServerHealth;
  final Future<PermissionSnapshot> Function()? loadPermissions;
  final Future<PackageInfo> Function()? loadPackageInfo;
  final Future<void> Function()? onShareApp;

  const SettingsScreen({
    super.key,
    this.premiumService,
    this.updateService,
    this.loadStorageUsage,
    this.clearCache,
    this.checkServerHealth,
    this.loadPermissions,
    this.loadPackageInfo,
    this.onShareApp,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final AppSettingsService _settings = AppSettingsService.instance;
  final LanguageService _languageService = LanguageService.instance;

  PremiumService? _premium;
  UpdateService? _update;

  StorageUsageSummary? _storage;
  bool _loadingStorage = true;
  bool _clearingCache = false;

  ServerHealthResult? _serverHealth;
  bool _checkingServer = true;

  PermissionSnapshot? _permissions;
  bool _loadingPermissions = true;

  PackageInfo? _packageInfo;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _premium = widget.premiumService ??
        (sl.isRegistered<PremiumService>() ? sl<PremiumService>() : null);
    _update = widget.updateService ??
        (sl.isRegistered<UpdateService>() ? sl<UpdateService>() : null);

    _settings.addListener(_onServiceChanged);
    _languageService.addListener(_onServiceChanged);
    _premium?.addListener(_onServiceChanged);

    _refreshAllDiagnostics();
  }

  @override
  void dispose() {
    _settings.removeListener(_onServiceChanged);
    _languageService.removeListener(_onServiceChanged);
    _premium?.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    setState(() {});
  }

  T? _maybeRead<T>() {
    try {
      return Provider.of<T>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshAllDiagnostics() async {
    await Future.wait([
      _fetchStorage(),
      _fetchPermissions(),
      _fetchServerHealth(),
      _fetchPackageInfo(),
    ]);
  }

  Future<void> _fetchStorage() async {
    if (mounted) setState(() => _loadingStorage = true);
    final loader =
        widget.loadStorageUsage ?? SettingsStorageHelper.computeStorageUsage;
    StorageUsageSummary result = StorageUsageSummary.empty;
    try {
      result = await loader();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _storage = result;
      _loadingStorage = false;
    });
  }

  Future<void> _fetchPermissions() async {
    if (mounted) setState(() => _loadingPermissions = true);
    final loader =
        widget.loadPermissions ?? () => SettingsStorageHelper.checkPermissions();
    PermissionSnapshot? snapshot;
    try {
      snapshot = await loader();
    } catch (_) {
      snapshot = const PermissionSnapshot(
        mediaGranted: false,
        notificationsGranted: false,
        installPackagesGranted: false,
      );
    }
    if (!mounted) return;
    setState(() {
      _permissions = snapshot;
      _loadingPermissions = false;
    });
  }

  Future<void> _fetchServerHealth() async {
    if (mounted) setState(() => _checkingServer = true);
    final checker =
        widget.checkServerHealth ?? () => SettingsStorageHelper.checkServerHealth();
    ServerHealthResult result;
    try {
      result = await checker();
    } catch (e) {
      result = ServerHealthResult(isOnline: false, errorMessage: e.toString());
    }
    if (!mounted) return;
    setState(() {
      _serverHealth = result;
      _checkingServer = false;
    });
  }

  Future<void> _fetchPackageInfo() async {
    final loader = widget.loadPackageInfo ?? PackageInfo.fromPlatform;
    try {
      final info = await loader();
      if (!mounted) return;
      setState(() => _packageInfo = info);
    } catch (_) {}
  }

  void _setTheme(bool isDark) {
    unawaited(_settings.setDarkTheme(isDark));
    _maybeRead<ThemeBloc>()?.add(
      ThemeEventChange(
        isDark ? ThemeEventType.toggleDark : ThemeEventType.toggleLight,
      ),
    );
  }

  Future<void> _setLanguage(SupportedLanguage language) async {
    final provider = _maybeRead<LanguageProvider>();
    if (provider != null) {
      await provider.changeLanguage(language);
    } else {
      await _languageService.changeLanguage(language);
    }
  }

  String _qualityLabel(DefaultVideoQuality quality) {
    switch (quality) {
      case DefaultVideoQuality.highest:
        return AppStrings.settingsQualityHighest;
      case DefaultVideoQuality.p1080:
        return AppStrings.settingsQuality1080;
      case DefaultVideoQuality.p720:
        return AppStrings.settingsQuality720;
      case DefaultVideoQuality.p480:
        return AppStrings.settingsQuality480;
      case DefaultVideoQuality.p360:
        return AppStrings.settingsQuality360;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showQualityPicker(_SettingsPalette palette) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.settingsDefaultQualityTitle,
                  style: TextStyle(
                    color: palette.fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  AppStrings.settingsDefaultQualityDesc,
                  style: TextStyle(color: palette.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                ...DefaultVideoQuality.values.map((quality) {
                  final selected = _settings.defaultQuality == quality;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Material(
                      color: selected ? palette.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          unawaited(_settings.setDefaultQuality(quality));
                          Navigator.pop(sheetContext);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected ? palette.accent : palette.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _qualityLabel(quality),
                                  style: TextStyle(
                                    color: palette.fg,
                                    fontSize: 14,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (selected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                  color: palette.accent,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handlePermissionTap(
    Future<bool> Function() requestPermission,
    bool currentlyGranted,
  ) async {
    if (!currentlyGranted) {
      try {
        await requestPermission();
      } catch (_) {}
      await _fetchPermissions();
    }
    if (!mounted) return;
    final snap = _permissions;
    final stillMissing = snap == null ||
        !snap.mediaGranted ||
        !snap.notificationsGranted ||
        !snap.installPackagesGranted;
    if (stillMissing && !currentlyGranted) {
      await Navigator.of(context).pushNamed(Routes.permissionSetup);
      await _fetchPermissions();
    }
  }

  Future<void> _handleClearCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    var freed = 0;
    try {
      final runner = widget.clearCache ?? SettingsStorageHelper.clearAppCache;
      freed = await runner();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _clearingCache = false);
    await _fetchStorage();
    _showSnack(
      AppStrings.settingsClearCacheDone(SettingsStorageHelper.formatBytes(freed)),
    );
  }

  Future<void> _confirmClearHistory(_SettingsPalette palette) async {
    var deleteFiles = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: palette.card,
            title: Text(
              AppStrings.settingsClearHistoryConfirmTitle,
              style: TextStyle(color: palette.fg, fontSize: 17),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.settingsClearHistoryConfirmBody,
                  style: TextStyle(color: palette.muted, fontSize: 13.5),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: deleteFiles,
                  onChanged: (val) =>
                      setDialogState(() => deleteFiles = val ?? false),
                  title: Text(
                    AppStrings.settingsClearHistoryDeleteFiles,
                    style: TextStyle(color: palette.fg, fontSize: 13.5),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(AppStrings.settingsCancel),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _SettingsPalette.destructiveButtonBg,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                ),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(AppStrings.settingsConfirm),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !mounted) return;

    final bloc = _maybeRead<DownloaderBloc>();
    if (bloc != null) {
      bloc.add(DownloaderClearHistory(deleteFiles: deleteFiles));
    } else if (deleteFiles) {
      try {
        final appPath = await DirHelper.getAppPath();
        final dir = Directory(appPath);
        if (dir.existsSync()) {
          await for (final entry in dir.list()) {
            if (entry is File) {
              await entry.delete();
            }
          }
        }
      } catch (_) {}
    }

    await _fetchStorage();
    _showSnack(AppStrings.settingsClearHistoryDone);
  }

  Future<void> _confirmResetDefaults(_SettingsPalette palette) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.card,
        title: Text(
          AppStrings.settingsResetTitle,
          style: TextStyle(color: palette.fg, fontSize: 17),
        ),
        content: Text(
          AppStrings.settingsResetConfirmBody,
          style: TextStyle(color: palette.muted, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(AppStrings.settingsCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _SettingsPalette.ctaViolet,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(AppStrings.settingsConfirm),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _settings.resetToDefaults();
    _maybeRead<ThemeBloc>()?.add(
      ThemeEventChange(
        _settings.isDarkTheme
            ? ThemeEventType.toggleDark
            : ThemeEventType.toggleLight,
      ),
    );
    _showSnack(AppStrings.settingsResetDone);
  }

  Future<void> _handleCheckUpdate() async {
    final update = _update;
    if (_checkingUpdate || update == null) {
      if (update == null) {
        _showSnack(AppStrings.appUpToDate);
      }
      return;
    }

    setState(() => _checkingUpdate = true);
    try {
      final info = await update.checkForUpdate();
      if (!mounted) return;
      if (info != null) {
        await showDialog<void>(
          context: context,
          barrierDismissible: !info.isForced,
          builder: (_) => UpdateDialog(
            updateInfo: info,
            updateService: update,
          ),
        );
      } else {
        _showSnack(AppStrings.appUpToDate);
      }
    } catch (_) {
      _showSnack(AppStrings.appUpToDate);
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  Future<void> _handleShareApp() async {
    final runner = widget.onShareApp ?? DirHelper.shareAppAPK;
    try {
      await runner();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final palette = _SettingsPalette.of(isDark);

    try {
      Provider.of<LanguageProvider>(context);
    } catch (_) {}

    final isPremium = _premium?.isPremium ?? false;
    final expiresAt = _premium?.expiresAt;
    final currentLang = _languageService.currentLanguage;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          children: [
            _SettingsHeader(
              palette: palette,
              onRefresh: _refreshAllDiagnostics,
            ),
            const SizedBox(height: 14),
            _MembershipHeroCard(
              palette: palette,
              isPremium: isPremium,
              expiresAt: expiresAt,
              hasPremiumService: _premium != null,
              onOpenPremium: _premium == null
                  ? () => Navigator.of(context).pushNamed(Routes.premiumPurchase)
                  : () => showPremiumDialog(
                        context,
                        premium: _premium!,
                        isPremium: isPremium,
                        onPremiumChanged: _onServiceChanged,
                      ),
              onOpenHistory: () =>
                  Navigator.of(context).pushNamed(Routes.premiumHistory),
            ),
            const SizedBox(height: 20),
            _SectionLabel(
              title: AppStrings.settingsSectionAppearance,
              palette: palette,
            ),
            _SectionCard(
              palette: palette,
              children: [
                _SegmentControlRow(
                  palette: palette,
                  title: AppStrings.settingsThemeTitle,
                  leftLabel: AppStrings.settingsThemeDark,
                  leftIcon: Icons.dark_mode_rounded,
                  leftSelected: isDark,
                  onLeftTap: () => _setTheme(true),
                  rightLabel: AppStrings.settingsThemeLight,
                  rightIcon: Icons.light_mode_rounded,
                  rightSelected: !isDark,
                  onRightTap: () => _setTheme(false),
                ),
                Divider(height: 1, color: palette.border),
                _SegmentControlRow(
                  palette: palette,
                  title: AppStrings.settingsLanguageTitle,
                  leftLabel: AppStrings.settingsLanguageId,
                  leftIcon: Icons.translate_rounded,
                  leftSelected: currentLang == SupportedLanguage.indonesian,
                  onLeftTap: () => _setLanguage(SupportedLanguage.indonesian),
                  rightLabel: AppStrings.settingsLanguageEn,
                  rightIcon: Icons.language_rounded,
                  rightSelected: currentLang == SupportedLanguage.english,
                  onRightTap: () => _setLanguage(SupportedLanguage.english),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionLabel(
              title: AppStrings.settingsSectionDownloader,
              palette: palette,
            ),
            _SectionCard(
              palette: palette,
              children: [
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.high_quality_rounded,
                  title: AppStrings.settingsDefaultQualityTitle,
                  subtitle: AppStrings.settingsDefaultQualityDesc,
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: palette.border),
                    ),
                    child: Text(
                      _qualityLabel(_settings.defaultQuality),
                      style: TextStyle(
                        color: palette.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  onTap: () => _showQualityPicker(palette),
                ),
                Divider(height: 1, color: palette.border),
                _SwitchSettingRow(
                  palette: palette,
                  icon: Icons.photo_library_outlined,
                  title: AppStrings.settingsAutoSaveGalleryTitle,
                  subtitle: AppStrings.settingsAutoSaveGalleryDesc,
                  value: _settings.autoSaveToGallery,
                  onChanged: (val) => unawaited(
                    _settings.setAutoSaveToGallery(val),
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _SwitchSettingRow(
                  palette: palette,
                  icon: Icons.bolt_rounded,
                  title: AppStrings.settingsAutoFetchSharedTitle,
                  subtitle: AppStrings.settingsAutoFetchSharedDesc,
                  value: _settings.autoFetchSharedLinks,
                  onChanged: (val) => unawaited(
                    _settings.setAutoFetchSharedLinks(val),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionLabel(
              title: AppStrings.settingsSectionNotifications,
              palette: palette,
            ),
            _SectionCard(
              palette: palette,
              children: [
                _SwitchSettingRow(
                  palette: palette,
                  icon: Icons.notifications_active_outlined,
                  title: AppStrings.settingsDownloadNotifTitle,
                  subtitle: AppStrings.settingsDownloadNotifDesc,
                  value: _settings.notificationsEnabled,
                  onChanged: (val) => unawaited(
                    _settings.setNotificationsEnabled(val),
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _PermissionStatusRow(
                  palette: palette,
                  icon: Icons.perm_media_outlined,
                  title: AppStrings.settingsPermissionMedia,
                  isLoading: _loadingPermissions,
                  granted: _permissions?.mediaGranted ?? false,
                  onTap: () => _handlePermissionTap(
                    () => PermissionService().ensureMediaAccess(),
                    _permissions?.mediaGranted ?? false,
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _PermissionStatusRow(
                  palette: palette,
                  icon: Icons.notifications_none_rounded,
                  title: AppStrings.settingsPermissionNotifications,
                  isLoading: _loadingPermissions,
                  granted: _permissions?.notificationsGranted ?? false,
                  onTap: () => _handlePermissionTap(
                    () => PermissionService().ensureNotificationAccess(),
                    _permissions?.notificationsGranted ?? false,
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _PermissionStatusRow(
                  palette: palette,
                  icon: Icons.system_update_alt_rounded,
                  title: AppStrings.settingsPermissionInstall,
                  isLoading: _loadingPermissions,
                  granted: _permissions?.installPackagesGranted ?? false,
                  onTap: () async {
                    await Navigator.of(context)
                        .pushNamed(Routes.permissionSetup);
                    await _fetchPermissions();
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionLabel(
              title: AppStrings.settingsSectionEngineStorage,
              palette: palette,
            ),
            _SectionCard(
              palette: palette,
              children: [
                _SwitchSettingRow(
                  palette: palette,
                  icon: Icons.memory_rounded,
                  title: AppStrings.settingsDirectYoutubeTitle,
                  subtitle: AppStrings.settingsDirectYoutubeDesc,
                  value: _settings.directYoutubeExtraction,
                  onChanged: (val) => unawaited(
                    _settings.setDirectYoutubeExtraction(val),
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _ServerHealthRow(
                  palette: palette,
                  checking: _checkingServer,
                  result: _serverHealth,
                  onRecheck: _fetchServerHealth,
                ),
                Divider(height: 1, color: palette.border),
                _StorageMetricsBlock(
                  palette: palette,
                  loading: _loadingStorage,
                  summary: _storage ?? StorageUsageSummary.empty,
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.cleaning_services_outlined,
                  title: AppStrings.settingsClearCacheTitle,
                  subtitle: AppStrings.settingsClearCacheDesc,
                  trailing: _clearingCache
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.chevron_right_rounded,
                          color: palette.muted,
                        ),
                  onTap: _handleClearCache,
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.delete_sweep_outlined,
                  title: AppStrings.settingsClearHistoryTitle,
                  subtitle: AppStrings.settingsClearHistoryDesc,
                  titleColor: palette.error,
                  iconColor: palette.error,
                  onTap: () => _confirmClearHistory(palette),
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.restart_alt_rounded,
                  title: AppStrings.settingsResetTitle,
                  subtitle: AppStrings.settingsResetDesc,
                  onTap: () => _confirmResetDefaults(palette),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionLabel(
              title: AppStrings.settingsSectionAbout,
              palette: palette,
            ),
            _SectionCard(
              palette: palette,
              children: [
                _InfoMetadataBlock(
                  palette: palette,
                  packageInfo: _packageInfo,
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.system_update_rounded,
                  title: AppStrings.checkUpdate,
                  subtitle: _checkingUpdate
                      ? AppStrings.settingsCheckingUpdate
                      : null,
                  trailing: _checkingUpdate
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.chevron_right_rounded,
                          color: palette.muted,
                        ),
                  onTap: _handleCheckUpdate,
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.share_rounded,
                  title: AppStrings.settingsShareApp,
                  subtitle: AppStrings.settingsShareAppDesc,
                  onTap: _handleShareApp,
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.privacy_tip_outlined,
                  title: AppStrings.privacyPolicy,
                  onTap: () => Navigator.of(context)
                      .pushNamed(Routes.legal, arguments: 0),
                ),
                Divider(height: 1, color: palette.border),
                _ActionNavigationRow(
                  palette: palette,
                  icon: Icons.description_outlined,
                  title: AppStrings.termsOfService,
                  onTap: () => Navigator.of(context)
                      .pushNamed(Routes.legal, arguments: 1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsPalette {
  final bool isDark;
  final Color card;
  final Color surface;
  final Color border;
  final Color fg;
  final Color muted;
  final Color accent;
  final Color ok;
  final Color warning;
  final Color error;

  static const Color ctaViolet = Color(0xFF7C3AED);

  const _SettingsPalette({
    required this.isDark,
    required this.card,
    required this.surface,
    required this.border,
    required this.fg,
    required this.muted,
    required this.accent,
    required this.ok,
    required this.warning,
    required this.error,
  });

  static const Color destructiveButtonBg = Color(0xFFDC2626);

  factory _SettingsPalette.of(bool isDark) {
    if (isDark) {
      return const _SettingsPalette(
        isDark: true,
        card: AppColors.cardDark,
        surface: AppColors.inputDark,
        border: AppColors.borderDark,
        fg: AppColors.foregroundDark,
        muted: AppColors.mutedForegroundDark,
        accent: Color(0xFFB794F4),
        ok: Color(0xFF4ADE80),
        warning: Color(0xFFFBBF24),
        error: Color(0xFFFCA5A5),
      );
    }
    return const _SettingsPalette(
      isDark: false,
      card: AppColors.cardLight,
      surface: AppColors.inputLight,
      border: AppColors.borderLight,
      fg: AppColors.foregroundLight,
      muted: Color(0xFF595959),
      accent: Color(0xFF7C3AED),
      ok: Color(0xFF15803D),
      warning: Color(0xFFB45309),
      error: Color(0xFFDC2626),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  final _SettingsPalette palette;
  final VoidCallback onRefresh;

  const _SettingsHeader({
    required this.palette,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.tabSettings,
                style: TextStyle(
                  color: palette.fg,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                AppStrings.settingsSubtitle,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.border),
          ),
          child: IconButton(
            tooltip: AppStrings.settingsRefreshTooltip,
            onPressed: onRefresh,
            icon: Icon(Icons.refresh_rounded, color: palette.accent),
          ),
        ),
      ],
    );
  }
}

class _MembershipHeroCard extends StatelessWidget {
  final _SettingsPalette palette;
  final bool isPremium;
  final DateTime? expiresAt;
  final bool hasPremiumService;
  final VoidCallback onOpenPremium;
  final VoidCallback onOpenHistory;

  const _MembershipHeroCard({
    required this.palette,
    required this.isPremium,
    required this.expiresAt,
    required this.hasPremiumService,
    required this.onOpenPremium,
    required this.onOpenHistory,
  });

  @override
  Widget build(BuildContext context) {
    final expiryText = expiresAt != null
        ? AppStrings.settingsExpiresOn(
            DateFormat('dd MMM yyyy').format(expiresAt!.toLocal()),
          )
        : AppStrings.settingsAdsDisabledSubtitle;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isPremium ? palette.ok : palette.border,
          width: isPremium ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.border),
                ),
                child: Icon(
                  isPremium
                      ? Icons.verified_rounded
                      : Icons.workspace_premium_outlined,
                  color: isPremium ? palette.ok : palette.accent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPremium
                          ? AppStrings.premiumActive
                          : AppStrings.settingsPremiumTitle,
                      style: TextStyle(
                        color: palette.fg,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isPremium ? expiryText : AppStrings.settingsUpgradeSubtitle,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _SettingsPalette.ctaViolet,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: onOpenPremium,
                  child: Text(
                    isPremium
                        ? AppStrings.settingsManageCta
                        : AppStrings.settingsUpgradeCta,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (hasPremiumService) ...[
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.fg,
                    side: BorderSide(color: palette.border),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: onOpenHistory,
                  icon: Icon(
                    Icons.receipt_long_outlined,
                    size: 18,
                    color: palette.accent,
                  ),
                  label: Text(AppStrings.settingsOrderHistory),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String title;
  final _SettingsPalette palette;

  const _SectionLabel({required this.title, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: palette.accent,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final _SettingsPalette palette;
  final List<Widget> children;

  const _SectionCard({
    required this.palette,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _SegmentControlRow extends StatelessWidget {
  final _SettingsPalette palette;
  final String title;
  final String leftLabel;
  final IconData leftIcon;
  final bool leftSelected;
  final VoidCallback onLeftTap;
  final String rightLabel;
  final IconData rightIcon;
  final bool rightSelected;
  final VoidCallback onRightTap;

  const _SegmentControlRow({
    required this.palette,
    required this.title,
    required this.leftLabel,
    required this.leftIcon,
    required this.leftSelected,
    required this.onLeftTap,
    required this.rightLabel,
    required this.rightIcon,
    required this.rightSelected,
    required this.onRightTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: palette.fg,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SegmentButton(
                    palette: palette,
                    label: leftLabel,
                    icon: leftIcon,
                    selected: leftSelected,
                    onTap: onLeftTap,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _SegmentButton(
                    palette: palette,
                    label: rightLabel,
                    icon: rightIcon,
                    selected: rightSelected,
                    onTap: onRightTap,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final _SettingsPalette palette;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.palette,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = selected ? Colors.white : palette.muted;
    return Material(
      color: selected ? _SettingsPalette.ctaViolet : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: fgColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchSettingRow extends StatelessWidget {
  final _SettingsPalette palette;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchSettingRow({
    required this.palette,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 22, color: palette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: palette.fg,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                value: value,
                activeThumbColor: Colors.white,
                activeTrackColor: _SettingsPalette.ctaViolet,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionStatusRow extends StatelessWidget {
  final _SettingsPalette palette;
  final IconData icon;
  final String title;
  final bool isLoading;
  final bool granted;
  final VoidCallback onTap;

  const _PermissionStatusRow({
    required this.palette,
    required this.icon,
    required this.title,
    required this.isLoading,
    required this.granted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = isLoading
        ? palette.muted
        : (granted ? palette.ok : palette.warning);
    final badgeIcon = isLoading
        ? Icons.hourglass_top_rounded
        : (granted ? Icons.check_circle_rounded : Icons.warning_amber_rounded);
    final badgeLabel = isLoading
        ? AppStrings.settingsPermissionChecking
        : (granted
            ? AppStrings.settingsPermissionGranted
            : AppStrings.settingsPermissionDenied);

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 21, color: palette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: palette.fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _StatusBadge(
                palette: palette,
                color: badgeColor,
                icon: badgeIcon,
                label: badgeLabel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerHealthRow extends StatelessWidget {
  final _SettingsPalette palette;
  final bool checking;
  final ServerHealthResult? result;
  final VoidCallback onRecheck;

  const _ServerHealthRow({
    required this.palette,
    required this.checking,
    required this.result,
    required this.onRecheck,
  });

  @override
  Widget build(BuildContext context) {
    final online = result?.isOnline ?? false;
    final latency = result?.latencyMs;
    final version = result?.ytdlpVersion;

    String statusLabel;
    IconData statusIcon;
    Color statusColor;

    if (checking) {
      statusLabel = AppStrings.settingsServerChecking;
      statusIcon = Icons.sync_rounded;
      statusColor = palette.muted;
    } else if (online) {
      statusLabel = latency != null
          ? AppStrings.settingsServerOnlineMs(latency)
          : AppStrings.settingsPermissionGranted;
      statusIcon = Icons.cloud_done_rounded;
      statusColor = palette.ok;
    } else {
      statusLabel = AppStrings.settingsServerOffline;
      statusIcon = Icons.cloud_off_rounded;
      statusColor = palette.error;
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Icon(Icons.dns_outlined, size: 22, color: palette.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.settingsServerStatusTitle,
                    style: TextStyle(
                      color: palette.fg,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _StatusBadge(
                        palette: palette,
                        color: statusColor,
                        icon: statusIcon,
                        label: statusLabel,
                      ),
                      if (!checking && online && version != null)
                        Text(
                          'yt-dlp $version',
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11.5,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: palette.accent,
                minimumSize: const Size(48, 48),
              ),
              onPressed: checking ? null : onRecheck,
              child: Text(
                AppStrings.settingsServerRecheck,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StorageMetricsBlock extends StatelessWidget {
  final _SettingsPalette palette;
  final bool loading;
  final StorageUsageSummary summary;

  const _StorageMetricsBlock({
    required this.palette,
    required this.loading,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  palette: palette,
                  label: AppStrings.settingsStorageDownloadsTitle,
                  value: loading
                      ? '...'
                      : SettingsStorageHelper.formatBytes(
                          summary.downloadsBytes,
                        ),
                  detail: loading
                      ? AppStrings.settingsStorageScanning
                      : AppStrings.settingsDownloadsCount(
                          summary.downloadsCount,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricTile(
                  palette: palette,
                  label: AppStrings.settingsStorageCacheTitle,
                  value: loading
                      ? '...'
                      : SettingsStorageHelper.formatBytes(summary.cacheBytes),
                  detail: loading
                      ? AppStrings.settingsStorageScanning
                      : 'Temp',
                ),
              ),
            ],
          ),
          if (!loading && summary.downloadPath.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              summary.downloadPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.muted, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final _SettingsPalette palette;
  final String label;
  final String value;
  final String detail;

  const _MetricTile({
    required this.palette,
    required this.label,
    required this.value,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: palette.fg,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _InfoMetadataBlock extends StatelessWidget {
  final _SettingsPalette palette;
  final PackageInfo? packageInfo;

  const _InfoMetadataBlock({
    required this.palette,
    required this.packageInfo,
  });

  @override
  Widget build(BuildContext context) {
    final versionValue = packageInfo != null
        ? 'v${packageInfo!.version} (${packageInfo!.buildNumber})'
        : '...';
    final packageValue = packageInfo?.packageName ?? '...';

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: palette.accent),
              const SizedBox(width: 8),
              Text(
                AppStrings.appInfo,
                style: TextStyle(
                  color: palette.fg,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _MetaLine(
            palette: palette,
            label: AppStrings.version,
            value: versionValue,
          ),
          const SizedBox(height: 6),
          _MetaLine(
            palette: palette,
            label: AppStrings.packageLabel,
            value: packageValue,
          ),
        ],
      ),
    );
  }
}

class _MetaLine extends StatelessWidget {
  final _SettingsPalette palette;
  final String label;
  final String value;

  const _MetaLine({
    required this.palette,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: palette.muted, fontSize: 12.5)),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.fg,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _ActionNavigationRow extends StatelessWidget {
  final _SettingsPalette palette;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? titleColor;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback onTap;

  const _ActionNavigationRow({
    required this.palette,
    required this.icon,
    required this.title,
    this.subtitle,
    this.titleColor,
    this.iconColor,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 22, color: iconColor ?? palette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: titleColor ?? palette.fg,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  Icon(Icons.chevron_right_rounded, color: palette.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final _SettingsPalette palette;
  final Color color;
  final IconData icon;
  final String label;

  const _StatusBadge({
    required this.palette,
    required this.color,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
