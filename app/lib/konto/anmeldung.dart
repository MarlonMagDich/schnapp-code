import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:schnapp/app/firebase_optionen.dart';

enum Weg { apple, google, email }

enum AnmeldeFehler {
  /// The person closed the window: no message.
  abgebrochen,
  falsch,
  emailUngueltig,
  emailVergeben,
  passwortSchwach,
  gesperrt,
  zuOft,
  keinNetz,
  anderesKonto,
  unbekannt,
}

class const AnmeldeAusnahme(final AnmeldeFehler fehler) implements Exception {
  @override
  String toString() => 'AnmeldeAusnahme(${fehler.name})';
}

/// Who somebody is, through Firebase; replaced in tests. All methods throw [AnmeldeAusnahme].
abstract interface class Anmeldung {
  bool get angemeldet;
  String? get email;

  /// How this account can sign in.
  Set<Weg> get wege;

  Future<void> mitApple();
  Future<void> mitGoogle();
  Future<void> mitEmail(String email, String passwort, {required bool neu});
  Future<void> passwortVergessen(String email);

  /// Signs the same account in once more; the server deletes only right after it.
  Future<void> nochmal(Weg weg, {String? passwort});

  Future<String> token({bool erneuern = false});
  Future<void> abmelden();
}

class FirebaseAnmeldung implements Anmeldung {
  FirebaseAuth get _auth => FirebaseAuth.instance;
  Future<void>? _google;

  @override
  bool get angemeldet {
    try {
      return _auth.currentUser != null;
    } on Object {
      return false; // Firebase did not start (main.dart reported it)
    }
  }

  @override
  String? get email => _auth.currentUser?.email;

  @override
  Set<Weg> get wege => {
    for (final p in _auth.currentUser?.providerData ?? const <UserInfo>[])
      ?switch (p.providerId) {
        'apple.com' => Weg.apple,
        'google.com' => Weg.google,
        'password' => Weg.email,
        _ => null,
      },
  };

  /// The address is needed to delete the account on the web page without the iPhone.
  AppleAuthProvider _apple() => AppleAuthProvider()..addScope('email');

  @override
  Future<void> mitApple() => _sicher(() => _auth.signInWithProvider(_apple()));

  @override
  Future<void> mitGoogle() => _sicher(() async {
    await _auth.signInWithCredential(await _googleNachweis());
  });

  Future<AuthCredential> _googleNachweis() async {
    final google = GoogleSignIn.instance;
    await (_google ??= google.initialize(
      clientId: defaultTargetPlatform == TargetPlatform.iOS
          ? firebaseOptionen().iosClientId
          : null,
      serverClientId: googleServerId,
    ));
    final konto = await google.authenticate();
    return GoogleAuthProvider.credential(idToken: konto.authentication.idToken);
  }

  @override
  Future<void> mitEmail(
    String email,
    String passwort, {
    required bool neu,
  }) => _sicher(
    () => neu
        ? _auth.createUserWithEmailAndPassword(email: email, password: passwort)
        : _auth.signInWithEmailAndPassword(email: email, password: passwort),
  );

  @override
  Future<void> passwortVergessen(String email) =>
      _sicher(() => _auth.sendPasswordResetEmail(email: email));

  @override
  Future<void> nochmal(Weg weg, {String? passwort}) => _sicher(() async {
    final nutzer = _auth.currentUser!;
    switch (weg) {
      case Weg.apple:
        final neu = await nutzer.reauthenticateWithProvider(_apple());
        // Apple asks for the connection to be ended too. Needs the key of AU-16 at Firebase; failing must not
        // keep anybody from deleting the account.
        if (neu.additionalUserInfo?.authorizationCode case final String code) {
          try {
            await _auth.revokeTokenWithAuthorizationCode(code);
          } on Object catch (fehler) {
            debugPrint('Apple: ${fehler.runtimeType}');
          }
        }
      case Weg.google:
        await nutzer.reauthenticateWithCredential(await _googleNachweis());
      case Weg.email:
        await nutzer.reauthenticateWithCredential(
          EmailAuthProvider.credential(
            email: nutzer.email!,
            password: passwort ?? '',
          ),
        );
    }
  });

  @override
  Future<String> token({bool erneuern = false}) async {
    final token = await _auth.currentUser?.getIdToken(erneuern);
    return token ?? (throw StateError('nobody is signed in'));
  }

  @override
  Future<void> abmelden() async {
    await _auth.signOut();
    try {
      await _google;
      if (_google != null) await GoogleSignIn.instance.signOut();
    } on Object catch (fehler) {
      debugPrint('Google: ${fehler.runtimeType}');
    }
  }

  Future<void> _sicher(Future<void> Function() tun) async {
    try {
      // Also the language of the emails
      await _auth.setLanguageCode('de');
      await tun();
    } on GoogleSignInException catch (fehler) {
      throw AnmeldeAusnahme(switch (fehler.code) {
        GoogleSignInExceptionCode.canceled ||
        GoogleSignInExceptionCode.interrupted => AnmeldeFehler.abgebrochen,
        _ => AnmeldeFehler.unbekannt,
      });
    } on FirebaseAuthException catch (fehler) {
      throw AnmeldeAusnahme(anmeldeFehler(fehler.code));
    } on Object catch (fehler) {
      debugPrint('Sign-in: ${fehler.runtimeType}');
      throw const AnmeldeAusnahme(AnmeldeFehler.unbekannt);
    }
  }
}

/// Firebase's codes; the systems do not all use the same ones.
AnmeldeFehler anmeldeFehler(String code) => switch (code) {
  'canceled' ||
  'web-context-canceled' ||
  'web-context-cancelled' ||
  'user-cancelled' => AnmeldeFehler.abgebrochen,
  'invalid-credential' ||
  'INVALID_LOGIN_CREDENTIALS' ||
  'wrong-password' ||
  'user-not-found' => AnmeldeFehler.falsch,
  'invalid-email' || 'missing-email' => AnmeldeFehler.emailUngueltig,
  'email-already-in-use' ||
  'account-exists-with-different-credential' ||
  'credential-already-in-use' => AnmeldeFehler.emailVergeben,
  'weak-password' ||
  'password-does-not-meet-requirements' => AnmeldeFehler.passwortSchwach,
  'user-disabled' => AnmeldeFehler.gesperrt,
  'too-many-requests' => AnmeldeFehler.zuOft,
  'network-request-failed' => AnmeldeFehler.keinNetz,
  'user-mismatch' => AnmeldeFehler.anderesKonto,
  _ => AnmeldeFehler.unbekannt,
};

final anmeldungProvider = Provider<Anmeldung>((_) => FirebaseAnmeldung());
