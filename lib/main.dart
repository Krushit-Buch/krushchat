import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:krushchat/Screens/Backup/restore_key_screen.dart';
import 'package:krushchat/Screens/chat_list_screen.dart';
import 'package:krushchat/Screens/login_screen.dart';
import 'package:krushchat/Screens/Onboarding/onboarding_screen.dart';
import 'package:krushchat/Screens/verify_email_screen.dart';
import 'package:krushchat/Services/account_deletion_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';

import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/theme/theme_controller.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/utils/app_check.dart';
import 'package:krushchat/utils/emulator.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import 'package:krushchat/widgets/krush_logo.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

// Must be a top-level function with this pragma, otherwise it is tree-shaken
// in release builds and background messages are dropped.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await connectEmulators();
  // Own engine: main() didn't run, so App Check isn't on yet. Needed once
  // Firestore enforces App Check (delivered receipts below).
  await activateAppCheck();
  logDebug('Background message received');
  await NotificationService.markDeliveredFromPush(message.data);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // SIL OFL 1.1: the bundled font's licence is listed with the others.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'IBM Plex Mono',
    ], await rootBundle.loadString('assets/fonts/IBMPlexMono-OFL.txt'));
  });

  // Force portrait mode only
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Persistent storage for ThemeController
  await GetStorage.init();

  // Initialize Firebase first
  await Firebase.initializeApp();
  // Debug + --dart-define=USE_EMULATOR=true only; before any Firestore use.
  await connectEmulators();
  await guardBackendSwitch();
  // Before any Firebase call that a backend may check (callables first).
  await activateAppCheck();

  // Finish an interrupted account deletion (local keys, Firestore cache)
  // before anything reads Firestore.
  await AccountDeletionService.finishPendingWipe();

  // v7 requirement: initialize GoogleSignIn.instance before any auth calls
  await GoogleSignIn.instance.initialize();

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // Initialise FCM token saving + local notification channels
  await NotificationService.init();

  // Register ThemeController & AuthController before the app boots
  Get.put(ThemeController());
  Get.put(AuthController());

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'KrushChat',

      // ── Theme system ─────────────────────────────────────────────────
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeController.to.themeMode,

      // ── Default page transitions ─────────────────────────────────────
      defaultTransition: Transition.native,

      // iOS keyboards have no dismiss key and Flutter text fields don't
      // unfocus on outside taps on mobile. A tap on empty space closes
      // the keyboard; taps on buttons/fields still go to them (deeper
      // recognizers win the gesture arena).
      builder: (context, child) {
        final app = GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: child,
        );
        // Never mistake an emulator build for the live app. Store
        // screenshots (emulator data, debug build) pass
        // --dart-define=HIDE_EMULATOR_RIBBON=true to leave it out.
        const hideRibbon = bool.fromEnvironment('HIDE_EMULATOR_RIBBON');
        return useEmulator && !hideRibbon
            ? Banner(
                message: 'EMULATOR',
                location: BannerLocation.topEnd,
                child: app,
              )
            : app;
      },

      // ── Auth-gated home ──────────────────────────────────────────────
      // The launch gate plays the logo intro once per cold start.
      home: _LaunchGate(
        child: Obx(() {
          final authCtrl = AuthController.to;
          if (authCtrl.isLoading.value) {
            return const _SplashScreen();
          }
          if (authCtrl.firebaseUser.value != null) {
            if (authCtrl.needsEmailVerification.value) {
              return const VerifyEmailScreen();
            }
            final gate = authCtrl.keyRestore.value;
            if (gate != KeyRestoreGate.none) {
              // Keyed so a state change rebuilds the screen from scratch.
              return RestoreKeyScreen(
                key: ValueKey(gate),
                checkFailed: gate == KeyRestoreGate.checkFailed,
              );
            }
            return authCtrl.isOnboardingDone.value
                ? const ChatListScreen()
                : const OnboardingScreen();
          }
          return const LoginScreen();
        }),
      ),
    );
  }
}

/// Holds [LaunchSplash] until the first auth check is done and the logo
/// intro has played, then fades to the app. Once per launch: later loading
/// (after a sign-in) uses [_SplashScreen] in the user's theme.
class _LaunchGate extends StatefulWidget {
  const _LaunchGate({required this.child});

  final Widget child;

  @override
  State<_LaunchGate> createState() => _LaunchGateState();
}

class _LaunchGateState extends State<_LaunchGate> {
  bool _introDone = false;
  bool _launched = false;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // Read the observable every time, or Obx has nothing to listen to.
      final loading = AuthController.to.isLoading.value;
      _launched = _launched || (_introDone && !loading);
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        switchInCurve: Curves.easeOutCubic,
        child: _launched
            // The splash sets light status-bar icons; screens without an
            // AppBar would keep them. Reset to the theme's default here.
            ? AnnotatedRegion<SystemUiOverlayStyle>(
                key: const ValueKey('app'),
                value: Theme.of(context).brightness == Brightness.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark,
                child: widget.child,
              )
            : LaunchSplash(
                key: const ValueKey('launch'),
                onIntroDone: () => setState(() => _introDone = true),
              ),
      );
    });
  }
}

/// Loading screen after a sign-in, while keys and profile load: the logo
/// at rest on the page background, in the user's theme.
class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Scaffold(
      backgroundColor: colors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KrushLogo(
              size: 64,
              front: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white
                  : BrandColors.ink,
              gap: colors.background,
            ),
            const SizedBox(height: 16),
            Text(
              'KrushChat',
              style: AppTextStyles.headlineMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 48),
            const KrushSpinner(size: 24),
          ],
        ),
      ),
    );
  }
}
