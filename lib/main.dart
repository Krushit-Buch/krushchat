import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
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
    return ScreenUtilInit(
      // Design baseline: 360×800 (standard Android reference)
      designSize: const Size(360, 800),
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (context, child) {
        return GetMaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'KrushChat',

          // ── Theme system ─────────────────────────────────────────────────
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeController.to.themeMode,

          // ── Default page transitions ─────────────────────────────────────
          defaultTransition: Transition.fadeIn,
          transitionDuration: const Duration(milliseconds: 250),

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
            // Never mistake an emulator build for the live app.
            return useEmulator
                ? Banner(
                    message: 'EMULATOR',
                    location: BannerLocation.topEnd,
                    child: app,
                  )
                : app;
          },

          // ── Auth-gated home ──────────────────────────────────────────────
          home: Obx(() {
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
        );
      },
    );
  }
}

/// Branded splash shown while Firebase auth state resolves.
class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0E1A),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Logo icon with soft glow
            Container(
              width: 80.r,
              height: 80.r,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF00D4AA), Color(0xFF6C3BFF)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00D4AA).withAlpha(90),
                    blurRadius: 32,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: Icon(
                Icons.chat_bubble_rounded,
                size: 38.r,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 20.h),
            Text(
              'KrushChat',
              style: TextStyle(
                fontSize: 28.sp,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: 0.5,
              ),
            ),
            SizedBox(height: 6.h),
            Text(
              'Connecting you, privately.',
              style: TextStyle(
                fontSize: 13.sp,
                color: Colors.white54,
                letterSpacing: 0.3,
              ),
            ),
            SizedBox(height: 48.h),
            // Branded spinner
            const KrushLoader(fullScreen: false),
          ],
        ),
      ),
    );
  }
}
