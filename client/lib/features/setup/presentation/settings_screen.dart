import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/config/api_config.dart';
import '../../../core/storage/settings_store.dart';
import '../../../shared/widgets/color_field.dart';
import '../../../shared/widgets/dream.dart';
import '../../../shared/widgets/saphire_logo.dart';
import '../../../shared/widgets/server_url_field.dart';
import '../../auth/data/auth_repository.dart';
import '../data/server_check.dart';

/// The settings, reached through the profile menu: a new server address,
/// checked and saved like in the setup, then sign in at that server – and the
/// design, which applies the moment it is picked (user story 78).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.repository,
    required this.dio,
  });

  final SettingsStore settings;
  final AuthRepository repository;
  final Dio dio;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _url;

  bool _isChecking = false;
  String? _note;

  /// The draft the colour field shows. The app only takes it over when the pointer is up,
  /// so dragging does not write to the keychain 60 times.
  late Color _accent;

  String get _hex =>
      '#${(_accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  @override
  void initState() {
    super.initState();
    // The field shows the address currently in use. Without a saved address
    // that is the start value from --dart-define.
    _url = TextEditingController(
      text: widget.settings.serverBase ?? apiBaseUrl,
    );

    _accent = widget.settings.accent ?? houseAccent;
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _changeServer() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isChecking = true;
      _note = null;
    });

    final base = normalizeBase(_url.text.trim());

    // The same address is no change: no request goes out, and the session
    // stays where it is.
    if (base.toLowerCase() == widget.settings.serverBase?.toLowerCase()) {
      context.go('/home');
      return;
    }

    final message = await checkServer(widget.dio, base);
    if (!mounted) return;
    setState(() => _isChecking = false);

    if (message != null) {
      setState(() => _note = message);
      return;
    }

    // The old session belongs to the old server, so log in again.
    await widget.repository.logout();
    // A server replaces the start without a server, otherwise the next start would stay there.
    await widget.settings.save(server: base, localMode: false);
    if (!mounted) return;
    context.go('/login');
  }

  void _resetTheme() {
    setState(() => _accent = houseAccent);
    widget.settings.resetTheme();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      // A phone's status and navigation bars are not app area: without this the last row
      // can end up under the navigation bar and cannot be scrolled into view.
      body: SafeArea(
        child: Column(
          children: [
            // The same corner as every other page: the brand does not jump between routes.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  const SaphireLogo(size: 44),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => context.go('/home'),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Zurück'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final columnWidth = constraints.maxWidth < 560.0
                          ? constraints.maxWidth
                          : 560.0;

                      return SizedBox(
                        width: columnWidth,
                        child: DreamCard(
                          radius: 24,
                          shadow: true,
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              DreamTitle('Einstellungen'),
                              const SizedBox(height: 22),
                              Text(
                                'Server',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 10),
                              Form(
                                key: _formKey,
                                child: ServerUrlField(
                                  controller: _url,
                                  enabled: !_isChecking,
                                ),
                              ),
                              if (_note != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.error.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: theme.colorScheme.error.withValues(
                                        alpha: 0.38,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    _note!,
                                    style: TextStyle(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: _isChecking ? null : _changeServer,
                                  child: Text(
                                    _isChecking
                                        ? 'Wird geprüft…'
                                        : 'Server ändern',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 22),
                              const Divider(),
                              const SizedBox(height: 22),
                              Text(
                                'Design',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Gilt für dieses Gerät.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'Helligkeit',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 8),
                              SegmentedButton<ThemeMode>(
                                segments: const [
                                  ButtonSegment(
                                    value: ThemeMode.system,
                                    label: Text('System'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.light,
                                    label: Text('Hell'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.dark,
                                    label: Text('Dunkel'),
                                  ),
                                ],
                                selected: {widget.settings.themeMode},
                                onSelectionChanged: (selection) => widget
                                    .settings
                                    .setTheme(themeMode: selection.first),
                              ),
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  Text(
                                    'Akzentfarbe',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                  const Spacer(),
                                  Text(
                                    _hex,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ColorField(
                                color: _accent,
                                onChanged: (color) =>
                                    setState(() => _accent = color),
                                onChangeEnd: () =>
                                    widget.settings.setTheme(accent: _accent),
                              ),
                              if (_accent != houseAccent &&
                                  contrastRatio(_accent, t.bg) < 3) ...[
                                const SizedBox(height: 8),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.info_outline_rounded,
                                      size: 18,
                                      color: t.warning,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Hinweis: Diese Farbe hat wenig Kontrast zum '
                                        'Hintergrund. Texte, Knöpfe und dünne Linien '
                                        'bekommen deshalb einen besser lesbaren Ton.',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: t.text),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: _resetTheme,
                                  icon: const Icon(Icons.restart_alt, size: 18),
                                  label: const Text('Zurücksetzen'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
