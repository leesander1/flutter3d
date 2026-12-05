/// The base for anything built in code that an app places in a scene: a
/// vehicle, a character, a prop. The model bench (`package:flutter3d_engine/
/// bench.dart`) shows any [Model], and games use the same classes, so a
/// model checked on the bench behaves the same in the game.
library;

import '../../flutter3d.dart';

/// Something a model can do on demand, for an app to offer as a button:
/// a [label] and what to [run].
typedef ModelAction = ({String label, void Function() run});

/// A model built in code into a [Scene3D].
///
/// Subclasses build their parts in [build], under [root]; the app places
/// the model by moving or turning [root], calls [tick] every frame, and may
/// offer its [actions] as buttons.
abstract class Model {
  Model(this.scene);

  final Scene3D scene;

  /// Everything hangs off this: move or turn it to place the model.
  late final Entity root;

  /// A short name, and one line about the model.
  String get name;
  String get blurb => '';

  /// Where a viewing camera should look, and how far back it should stand
  /// to see all of it.
  Vector3 get focus;
  double get viewDistance;

  /// Close-up targets for the bench's preview stills: the front and back.
  Vector3 get noseView => focus;
  Vector3 get tailView => focus;

  /// Build the model into [scene]: set [root] and add the parts under it.
  void build();

  /// Called every frame with the seconds since the last one: animate,
  /// flash lamps, fly projectiles.
  void tick(double dt) {}

  /// Things the model can do on demand (fire a missile, open the doors).
  /// The labels may change with the model's state ("Afterburner on" /
  /// "off"), so read them again after running one.
  List<ModelAction> get actions => const <ModelAction>[];

  /// Switch the model's lamps on or off (the bench's light switch), and
  /// for vehicles the brake lamps.
  void setLights({bool? headlights, bool? brake}) {}
}
