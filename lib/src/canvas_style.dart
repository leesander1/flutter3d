/// Styles the HTML canvas a GPU scene draws into (a no-op off the web).
library;

export 'canvas_style_stub.dart'
    if (dart.library.js_interop) 'canvas_style_web.dart';
