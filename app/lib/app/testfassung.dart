import 'package:flutter/foundation.dart';

/// Test builds contain the gallery. Release builds only with
/// `--dart-define=TESTFASSUNG=true`; without it the compiler removes the gallery.
const bool testfassung = kDebugMode || bool.fromEnvironment('TESTFASSUNG');
