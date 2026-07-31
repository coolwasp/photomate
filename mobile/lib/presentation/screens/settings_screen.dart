import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n/l10n.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../data/local/transfer_preferences.dart';

/// 设置页：传输选项、语言、关于影伴 / 关于作者
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _forceLoading = true;
  bool _forceRetransfer = false;

  @override
  void initState() {
    super.initState();
    _loadForce();
  }

  Future<void> _loadForce() async {
    final v = await TransferPreferences.isForceRetransfer();
    if (!mounted) return;
    setState(() {
      _forceRetransfer = v;
      _forceLoading = false;
    });
  }

  Future<void> _setForce(bool value) async {
    setState(() => _forceRetransfer = value);
    await TransferPreferences.setForceRetransfer(value);
  }

  Future<void> _showLanguagePicker() async {
    final localeCtrl = context.read<LocaleController>();
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  L10n.t('label.language'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final lang in AppLanguage.supported)
                ListTile(
                  title: Text(localeCtrl.labelFor(lang.tag)),
                  trailing: localeCtrl.isSelected(lang.tag)
                      ? const Icon(Icons.check, color: AppTheme.primaryWarm)
                      : null,
                  onTap: () async {
                    await localeCtrl.setLocale(lang.tag);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) setState(() {});
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final localeCtrl = context.watch<LocaleController>();

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t('settings.title')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _sectionTitle(L10n.t('settings.section_transfer')),
          Card(
            child: _forceLoading
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    title: Text(
                      L10n.t('setting.force_retransfer'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        L10n.t('setting.force_retransfer_hint'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ),
                    value: _forceRetransfer,
                    activeThumbColor: AppTheme.primaryWarm,
                    onChanged: _setForce,
                  ),
          ),
          const SizedBox(height: 20),
          _sectionTitle(L10n.t('settings.section_general')),
          Card(
            child: ListTile(
              leading: const Icon(Icons.language, color: AppTheme.primaryWarm),
              title: Text(L10n.t('label.language')),
              subtitle: Text(localeCtrl.labelFor(localeCtrl.preferenceTag)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _showLanguagePicker,
            ),
          ),
          const SizedBox(height: 20),
          _sectionTitle(L10n.t('settings.section_about')),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.info_outline,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('settings.about_photomate')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => AboutPhotoMateScreen.open(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.person_outline,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('settings.about_author')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => AboutAuthorScreen.open(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}

/// 关于影伴：简介、检查更新、开源声明
class AboutPhotoMateScreen extends StatefulWidget {
  const AboutPhotoMateScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const AboutPhotoMateScreen()),
    );
  }

  @override
  State<AboutPhotoMateScreen> createState() => _AboutPhotoMateScreenState();
}

class _AboutPhotoMateScreenState extends State<AboutPhotoMateScreen> {
  String _version = '';

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _version = '${info.version}+${info.buildNumber}';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _version = '1.0.1');
    }
  }

  Future<void> _checkUpdate() async {
    final uri = Uri.parse('https://github.com/coolwasp');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t('settings.open_link_failed'))),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          L10n.t('settings.check_update_hint', {'Version': _version}),
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _showLicenses() {
    showLicensePage(
      context: context,
      applicationName: L10n.t('app.name'),
      applicationVersion: _version.isEmpty ? null : _version,
      applicationLegalese: L10n.t('about.photomate_legalese'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t('settings.about_photomate')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Center(
            child: Column(
              children: [
                const Icon(
                  Icons.photo_camera_front,
                  size: 56,
                  color: AppTheme.primaryWarm,
                ),
                const SizedBox(height: 12),
                Text(
                  L10n.t('app.name'),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _version.isEmpty
                      ? L10n.t('settings.version_loading')
                      : L10n.t('settings.version', {'Version': _version}),
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            L10n.t('about.photomate_intro'),
            style: const TextStyle(
              fontSize: 15,
              height: 1.55,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            L10n.t('about.photomate_features'),
            style: const TextStyle(
              fontSize: 14,
              height: 1.5,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 24),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.system_update_alt,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('settings.check_update')),
                  subtitle: Text(L10n.t('settings.check_update_sub')),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: _checkUpdate,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.description_outlined,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('settings.oss_licenses')),
                  subtitle: Text(L10n.t('settings.oss_licenses_sub')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showLicenses,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            L10n.t('about.oss_summary'),
            style: const TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 关于作者
class AboutAuthorScreen extends StatelessWidget {
  const AboutAuthorScreen({super.key});

  static const githubOrg = 'https://github.com/coolwasp';
  static const homepage = 'https://www.huangfeng.org.cn';
  static const email = 'coolwasp@163.com';

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const AboutAuthorScreen()),
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t('settings.open_link_failed'))),
      );
    }
  }

  Future<void> _openEmail(BuildContext context) async {
    final uri = Uri(
      scheme: 'mailto',
      path: email,
    );
    final ok = await launchUrl(uri);
    if (!context.mounted) return;
    if (!ok) {
      await Clipboard.setData(const ClipboardData(text: email));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t('settings.email_copied'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t('settings.about_author')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            L10n.t('about.author_body'),
            style: const TextStyle(
              fontSize: 15,
              height: 1.6,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 24),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.code, color: AppTheme.primaryWarm),
                  title: Text(L10n.t('about.github_org')),
                  subtitle: const Text(githubOrg),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openUrl(context, githubOrg),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.language,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('about.homepage')),
                  subtitle: const Text(homepage),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openUrl(context, homepage),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.email_outlined,
                    color: AppTheme.primaryWarm,
                  ),
                  title: Text(L10n.t('about.contact')),
                  subtitle: const Text(email),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openEmail(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
