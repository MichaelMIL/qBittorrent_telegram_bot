import 'dart:io';

import 'package:flutter/services.dart';

/// The app's real fonts, for tests about what fits: every glyph of the test
/// font is a square, about twice as wide. Call it in `setUpAll`.
Future<void> loadAppFonts() async {
  for (final (family, file) in const [
    ('Heebo', 'assets/fonts/Heebo-wght.ttf'),
    ('AppSymbols', 'assets/fonts/NotoSansMath-symbols.ttf'),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}
