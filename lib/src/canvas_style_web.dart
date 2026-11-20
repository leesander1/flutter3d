import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Fill the slot and let pointer events fall through to Flutter.
void styleSceneCanvas(Object element) {
  final style = (element as JSObject).getProperty<JSObject>('style'.toJS);
  style
    ..setProperty('width'.toJS, '100%'.toJS)
    ..setProperty('height'.toJS, '100%'.toJS)
    ..setProperty('display'.toJS, 'block'.toJS)
    ..setProperty('pointerEvents'.toJS, 'none'.toJS);
}
