import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:north_star/services/auth_service.dart';
import 'package:north_star/models/user_model.dart';
import 'package:north_star/features/auth/presentation/login_screen.dart';
import 'package:north_star/features/auth/presentation/forgot_password_screen.dart';
import 'package:north_star/features/auth/presentation/reset_password_screen.dart';
import 'package:north_star/features/auth/presentation/first_login_screen.dart';
import 'package:north_star/features/auth/presentation/student_register_screen.dart';
import 'package:north_star/features/admin/presentation/admin_dashboard_screen.dart';
import 'package:north_star/features/trainer/trainer_dashboard_screen.dart';
import 'package:north_star/features/trainer/billing_return_screen.dart';
import 'package:north_star/features/student/student_dashboard_screen.dart';
import 'package:north_star/features/student/student_intake_screen.dart';
import 'package:north_star/features/gym/gym_dashboard_screen.dart';
import 'package:north_star/features/shared/widgets/loading_screen.dart';

/// Route names
class AppRoutes {
  static const String splash = '/';
  static const String login = '/login';
  static const String register = '/register';
  static const String forgotPassword = '/forgot-password';
  static const String resetPassword = '/reset-password';
  static const String firstLogin = '/first-login';

  // Admin routes
  static const String adminDashboard = '/admin';
  static const String adminTrainers = '/admin/trainers';
  static const String adminTrainerDetail = '/admin/trainers/:id';
  static const String adminSubscriptions = '/admin/subscriptions';
  static const String adminNotifications = '/admin/notifications';

  // Trainer routes
  static const String trainerDashboard = '/trainer';
  static const String trainerStudents = '/trainer/students';
  static const String trainerRoutines = '/trainer/routines';

  // Mercado Pago checkout return (back_url of mp-subscribe). Trainer-only,
  // lives outside /trainer because the URL is fixed server-side.
  static const String billingReturn = '/billing/return';

  // Gym routes
  static const String gymDashboard = '/gym';

  // Student routes
  static const String studentDashboard = '/student';
  static const String studentIntake = '/student/intake';
  static const String studentRoutine = '/student/routine';
  static const String studentProgress = '/student/progress';
}

/// Root navigator key — used by the web swipe-back handler to pop
/// Navigator.push'd screens when the browser back gesture is trapped.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Router provider
final routerProvider = Provider<GoRouter>((ref) {
  // Use read instead of watch to avoid rebuilding GoRouter on auth changes
  final authNotifier = ref.read(authProvider.notifier);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    // Replace (never push) browser history entries on web. Auth-flow
    // redirects were pushing stale splash/login entries; iOS swipe-back then
    // revealed their Safari snapshots — seen as a loading-screen flash.
    routerNeglect: true,
    initialLocation: AppRoutes.splash,
    debugLogDiagnostics: true,
    // Use refreshListenable to trigger redirects on auth state changes
    refreshListenable: GoRouterRefreshStream(authNotifier.stream),
    redirect: (context, state) {
      // Read current state from provider directly
      // We rely on refreshListenable to trigger this callback
      final authState = ref.read(authProvider);

      final isAuthenticated = authState.status == AuthStatus.authenticated;
      final isLoading =
          authState.status == AuthStatus.loading ||
          authState.status == AuthStatus.initial;
      final isProfileLoading = isAuthenticated && authState.user == null;
      final isLoginRoute =
          state.matchedLocation == AppRoutes.login ||
          state.matchedLocation == AppRoutes.register ||
          state.matchedLocation == AppRoutes.forgotPassword ||
          state.matchedLocation == AppRoutes.resetPassword ||
          state.matchedLocation == AppRoutes.firstLogin;
      final isSplash = state.matchedLocation == AppRoutes.splash;
      final isBillingReturn =
          state.matchedLocation == AppRoutes.billingReturn;
      final isResetRoute = state.matchedLocation == AppRoutes.resetPassword;
      // A fresh recovery-email link (/reset-password?token_hash=…): reachable
      // signed out, and signed in as someone else (verifying it switches the
      // session to the account being recovered).
      final hasRecoveryToken = isResetRoute &&
          (state.uri.queryParameters['token_hash']?.isNotEmpty ?? false);

      // While auth is resolving (initial load, sign-in, or Supabase background
      // token refresh) stay on the current route. On first launch the initial
      // location is '/' (splash) so the user naturally waits there. If auth
      // resolves while the user is already inside the app we must not redirect
      // them away — doing so causes the swipe-back loading-screen flash.
      if (isLoading || isProfileLoading) {
        // Exception: a COLD boot / deep link where we don't yet know who the
        // user is. Returning null here would render whatever role route the
        // URL points at (e.g. /trainer typed by a student) before the role
        // gate below can run — flashing another role's dashboard for a second
        // until auth resolves. Park on the splash loader instead until we know
        // the role. Once we have a (possibly stale) user we keep returning
        // null so an in-app background reload doesn't flash the loader.
        // /billing/return is kept (the screen only polls the user's own
        // subscription row; the role gate below still applies once known).
        if (authState.user == null &&
            !isSplash &&
            !isLoginRoute &&
            !isBillingReturn) {
          return AppRoutes.splash;
        }
        return null;
      }

      // Not authenticated
      if (!isAuthenticated) {
        if (isLoginRoute) {
          return null;
        }
        return AppRoutes.login;
      }

      // Session opened from a verified password-recovery link: pin it to the
      // bare reset screen until a new password is set. Also strips the spent
      // token_hash from the URL.
      if (authNotifier.isPasswordRecovery) {
        return isResetRoute && state.uri.queryParameters.isEmpty
            ? null
            : AppRoutes.resetPassword;
      }

      if (hasRecoveryToken) return null;

      // Authenticated - redirect to role-based dashboard if on auth/splash pages
      if (isLoginRoute || isSplash) {
        final studentSetup = _studentSetupRoute(authState.user);
        if (studentSetup != null) return studentSetup;
        return _getDashboardRoute(authState.user?.role);
      }

      // Role-based access control: a user may only enter routes that belong to
      // their own role. Typing another role's URL (e.g. a student opening
      // /trainer or /admin) bounces them back to their own dashboard. The data
      // behind those screens is already protected by RLS, but the UI must not
      // be reachable at all.
      final allowedPrefix = _roleRoutePrefix(authState.user?.role);
      final isTrainerBillingReturn =
          isBillingReturn && authState.user?.role == UserRole.trainer;
      if (allowedPrefix != null &&
          !isTrainerBillingReturn &&
          !state.matchedLocation.startsWith(allowedPrefix)) {
        return _getDashboardRoute(authState.user?.role);
      }

      // Enforce the student setup flow (onboarding, then the intake form)
      // before letting students into the rest of the app.
      final studentSetup = _studentSetupRoute(authState.user);
      if (studentSetup != null &&
          state.matchedLocation != studentSetup) {
        return studentSetup;
      }

      return null;
    },
    routes: [
      // Splash/Loading
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const LoadingScreen(),
      ),

      // Auth routes
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (context, state) {
          final trainerId = state.uri.queryParameters['trainer'];
          final email = state.uri.queryParameters['email'];
          return StudentRegisterScreen(
            trainerId: trainerId,
            initialEmail: email,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.forgotPassword,
        builder: (context, state) => const ForgotPasswordScreen(),
      ),
      GoRoute(
        path: AppRoutes.resetPassword,
        builder: (context, state) => ResetPasswordScreen(
          tokenHash: state.uri.queryParameters['token_hash'],
          type: state.uri.queryParameters['type'],
        ),
      ),

      // First login (invitation)
      GoRoute(
        path: AppRoutes.firstLogin,
        builder: (context, state) {
          final token = state.uri.queryParameters['token'] ?? '';
          return FirstLoginScreen(token: token);
        },
      ),

      // Admin routes
      GoRoute(
        path: AppRoutes.adminDashboard,
        builder: (context, state) => const AdminDashboardScreen(),
      ),

      // Trainer routes
      GoRoute(
        path: AppRoutes.trainerDashboard,
        builder: (context, state) => const TrainerDashboardScreen(),
      ),

      GoRoute(
        path: AppRoutes.billingReturn,
        builder: (context, state) => const BillingReturnScreen(),
      ),

      // Gym routes
      GoRoute(
        path: AppRoutes.gymDashboard,
        builder: (context, state) => const GymDashboardScreen(),
      ),

      // Student routes
      GoRoute(
        path: AppRoutes.studentDashboard,
        builder: (context, state) => const StudentDashboardScreen(),
      ),
      GoRoute(
        path: AppRoutes.studentIntake,
        builder: (context, state) => const StudentIntakeScreen(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text('Página no encontrada: ${state.matchedLocation}'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => context.go(AppRoutes.splash),
              child: const Text('Ir al inicio'),
            ),
          ],
        ),
      ),
    ),
  );
});

/// A class that converts a stream to a Listenable for GoRouter
class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(Stream<dynamic> stream) {
    notifyListeners();
    _subscription = stream.asBroadcastStream().listen(
      (dynamic _) => notifyListeners(),
    );
  }

  late final dynamic _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

/// The required setup step a student must complete before entering the app:
/// the intake questionnaire. Returns null when the user is not a student or
/// has already completed the intake (or is unresolved).
///
/// The height/weight onboarding screen has been removed — height and weight
/// are now captured inside the intake form itself.
String? _studentSetupRoute(UserModel? user) {
  if (user == null || user.role != UserRole.student) return null;
  if (!user.hasCompletedIntake) return AppRoutes.studentIntake;
  return null;
}

/// The route-path prefix a given role is allowed to access. Each role's screens
/// live under a distinct prefix (`/admin`, `/trainer`, `/student`), so this
/// doubles as the access-control boundary for the router. Returns null for an
/// unknown role, in which case no prefix gate is applied.
String? _roleRoutePrefix(UserRole? role) {
  switch (role) {
    case UserRole.admin:
      return '/admin';
    case UserRole.trainer:
      return '/trainer';
    case UserRole.student:
      return '/student';
    case UserRole.gym:
      return '/gym';
    default:
      return null;
  }
}

/// Get dashboard route based on user role
String _getDashboardRoute(UserRole? role) {
  switch (role) {
    case UserRole.admin:
      return AppRoutes.adminDashboard;
    case UserRole.trainer:
      return AppRoutes.trainerDashboard;
    case UserRole.student:
      return AppRoutes.studentDashboard;
    case UserRole.gym:
      return AppRoutes.gymDashboard;
    default:
      return AppRoutes.login;
  }
}
