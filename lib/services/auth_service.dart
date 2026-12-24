import 'dart:async';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/platform_utils.dart';

/// Authentication service wrapping Supabase Auth with Google providers.
/// Supports guest mode where users can use the app without signing in.
class AuthService {
  final SupabaseClient? _clientOverride;

  AuthService({SupabaseClient? client}) : _clientOverride = client;

  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

  /// Current authenticated user, or null if guest.
  User? get currentUser => _client.auth.currentUser;

  /// True if user is not signed in (guest mode).
  bool get isGuest => currentUser == null;

  /// User's email if signed in.
  String? get email => currentUser?.email;

  /// User's Supabase UID if signed in.
  String? get userId => currentUser?.id;

  /// Signs in with a Google account. Null when the user gave up, or when the
  /// browser leaves the web app for Google's page: it comes back signed in.
  Future<User?> signInWithGoogle() async {
    if (PlatformUtils.isWeb) {
      await _client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: Uri.base.toString(),
      );
      return null;
    }
    return PlatformUtils.isIOS ? _signInWithSafari() : _signInOnAndroid();
  }

  /// Google's page in Safari, which returns through [_iosRedirect]. Google's
  /// own iOS login is bound to one bundle id, and SideStore changes it.
  Future<User?> _signInWithSafari() async {
    final signedIn = _client.auth.onAuthStateChange
        .firstWhere((state) => state.event == AuthChangeEvent.signedIn)
        .timeout(const Duration(minutes: 5));
    final opened = await _client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: _iosRedirect,
    );
    if (!opened) {
      signedIn.ignore();
      return null;
    }
    try {
      return (await signedIn).session?.user;
    } on TimeoutException {
      return null;
    }
  }

  /// The scheme is in ios/Runner/Info.plist, the whole address among the
  /// redirect URLs of the Supabase project.
  static const _iosRedirect = 'kalorat://login';

  Future<User?> _signInOnAndroid() async {
    final google = GoogleSignIn(
      // The web client of the Supabase project; Google issues the ID token
      // for it.
      serverClientId:
          '858277632380-p1juadqdn8pph9aipa6ju6esusi3f9f4.apps.googleusercontent.com',
      scopes: ['openid', 'email', 'profile'],
    );
    final account = await google.signIn();
    if (account == null) return null;
    final tokens = await account.authentication;
    final idToken = tokens.idToken;
    if (idToken == null) throw const AuthException('No ID token from Google');
    final response = await _client.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: tokens.accessToken,
    );
    return response.user;
  }

  /// Whether the session still holds, after renewing it. False when the user
  /// has to sign in again; throws when the server cannot be reached.
  Future<bool> refreshSession() async {
    if (_client.auth.currentSession == null) return false;
    try {
      await _client.auth.refreshSession();
      return true;
    } on AuthRetryableFetchException {
      rethrow;
    } on AuthException {
      await _client.auth.signOut(scope: SignOutScope.local);
      return false;
    }
  }

  /// Sign out and return to guest mode.
  /// Local data is preserved.
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  /// Delete the user's account and all associated cloud data.
  /// This is irreversible.
  Future<void> deleteAccount() async {
    final user = currentUser;
    if (user == null) return;

    try {
      // Call the 'delete_user' RPC function to delete from auth.users
      // The user must create this function in Supabase (see documentation)
      await _client.rpc('delete_user');
    } catch (e) {
      // Fallback: manual data deletion if RPC fails or doesn't exist
      await _client.from('meals').delete().eq('user_id', user.id);
      await _client.from('weights').delete().eq('user_id', user.id);
      await _client.from('sync_tombstones').delete().eq('user_id', user.id);
      await _client.from('profiles').delete().eq('id', user.id);
    }

    // Sign out
    await signOut();
  }
}
