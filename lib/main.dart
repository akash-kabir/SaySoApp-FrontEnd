import 'screens/lock_boundary.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'core/theme/app_theme.dart';
import 'core/theme/screen_theme.dart';
import 'core/theme/theme_provider.dart';
import 'core/router/app_router.dart';
import 'providers/chat_providers.dart';
import 'services/storage/storage_service.dart';
import 'services/analytics/analytics_service.dart';
import 'services/backup/device_backup_store.dart';
import 'services/crypto/crypto_service.dart';
import 'services/notification/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Suppress diagnostic output in release builds.
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // Firebase registration and local recovery are independent. Keep both
  // ready before any route can read account data or process a notification.
  final firebase = _prepareFirebase();
  try {
    await StorageService.init();
    await DeviceBackupStore.recoverAtStartup();
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(30),
                child: Text(
                  'Sayso couldn’t open your chat storage. Check available space and restart the app. Keep your app data intact.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 17),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }

  await firebase;
  AnalyticsService.start(StorageService.historyOwner);
  final initialRoute = StorageService.determineInitialRoute();

  runApp(
    ValueListenableBuilder<int>(
      valueListenable: StorageService.signedOut,
      builder: (_, generation, _) => ProviderScope(
        key: ValueKey(generation),
        overrides: [
          initialLocationProvider.overrideWithValue(
            generation == 0 ? initialRoute : '/terms',
          ),
        ],
        child: const Sayso(),
      ),
    ),
  );

  WidgetsBinding.instance.addPostFrameCallback((_) => _initDeferredServices());
}

Future<void> _prepareFirebase() async {
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    debugPrint('Firebase init: $e');
  }
}

void _initDeferredServices() async {
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  try {
    await CryptoService.init();
    if (StorageService.historyOwner.isNotEmpty) {
      await CryptoService.ensureIdentityKeyPair();
    }
  } catch (e) {
    debugPrint('Background CryptoService init error: $e');
  }
}

class Sayso extends ConsumerWidget {
  const Sayso({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goRouter = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final appLang = ref.watch(appLanguageProvider);

    return MaterialApp.router(
      title: 'Sayso',
      debugShowCheckedModeBanner: false,
      locale: Locale(appLang),
      supportedLocales: const [
        Locale('en'),
        Locale('hi'),
        Locale('es'),
        Locale('fr'),
        Locale('de'),
        Locale('pt'),
        Locale('ar'),
        Locale('ja'),
      ],
      localeResolutionCallback: (_, _) => const Locale('en'),
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: goRouter,
      themeAnimationDuration: Duration.zero,
      builder: (_, child) => ScreenTheme(
        child: ValueListenableBuilder<String>(
          valueListenable: StorageService.accountChanges,
          builder: (_, owner, _) =>
              AppLockBoundary(key: ValueKey(owner), child: child!),
        ),
      ),
    );
  }
}
