import "package:flutter/material.dart";

import "../l10n/generated/king_localizations.dart";
import "controller/king_controller.dart";
import "language_preferences.dart";
import "screens/auth_screen.dart";
import "screens/home_screen.dart";
import "services/supabase_auth_service.dart";
import "theme/king_theme.dart";

class KingApp extends StatefulWidget {
  const KingApp({required this.languages, super.key});

  final LanguagePreferences languages;

  @override
  State<KingApp> createState() => _KingAppState();
}

class _KingAppState extends State<KingApp> {
  final KingController controller = KingController();
  final SupabaseAuthService authService = SupabaseAuthService();
  bool isAuthenticated = false;
  bool isCheckingSession = true;

  @override
  void initState() {
    super.initState();
    restoreSession();
  }

  Future<void> restoreSession() async {
    if (!mounted) return;
    setState(() {
      isAuthenticated = authService.hasSession;
      isCheckingSession = false;
    });
  }

  Future<String?> enterAsGuest() async {
    final error = await authService.signInAsGuest();
    if (error == null && mounted) {
      setState(() => isAuthenticated = true);
    }
    return error;
  }

  Future<void> signOut() async {
    await authService.signOut();
    controller.reset(clearDrafts: true);
    if (mounted) setState(() => isAuthenticated = false);
  }

  @override
  Widget build(BuildContext context) {
    return LanguageScope(
      preferences: widget.languages,
      child: ListenableBuilder(
        listenable: widget.languages,
        builder: (context, child) => MaterialApp(
          onGenerateTitle: (context) => KingLocalizations.of(context).brand,
          locale: widget.languages.locale,
          supportedLocales: KingLocalizations.supportedLocales,
          localizationsDelegates: KingLocalizations.localizationsDelegates,
          debugShowCheckedModeBanner: false,
          theme: KingTheme.light,
          home: isCheckingSession
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : isAuthenticated
                  ? HomeScreen(controller: controller, onSignOut: signOut)
                  : AuthScreen(onGuest: enterAsGuest),
        ),
      ),
    );
  }
}
