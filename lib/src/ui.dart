/// Game UI layer — build game interfaces out of the *same* Flutter widgets
/// you use everywhere else.
///
/// The engine-side UI is a small declarative tree ([UiNode]) you can mutate
/// from game logic, then [UiLayer] renders that tree as genuine Flutter
/// widgets: an [UiButton] becomes a real `Material` + `InkWell` button, an
/// [UiPanel] becomes a `Container`, [UiText] becomes `Text`. Because the
/// renderer is Flutter's own widget tree, hit-testing, focus, accessibility,
/// and look-and-feel are exactly like normal Flutter UI — nothing custom.
///
///     final ui = UiLayer(
///       root: UiPanel(children: [
///         UiText('Tap a tile'),
///         UiButton('Place', onPressed: () => dispatchPlace()),
///       ]),
///     );
///     runApp(MaterialApp(home: ui));
library;

import 'package:material_ui/material_ui.dart';

/// Base class for every node in the engine's UI tree.
class UiNode {
  const UiNode({this.key, this.children = const []});

  final Key? key;
  final List<UiNode> children;
}

/// A text label.
class UiText extends UiNode {
  UiText(this.text, {super.key, TextStyle? style})
      : style = style ?? const TextStyle(color: Colors.white, fontSize: 16);

  final String text;
  final TextStyle style;
}

/// A rectangular panel / container. Rendered as a Flutter `Container`.
class UiPanel extends UiNode {
  const UiPanel({super.key, super.children, this.color = Colors.transparent, this.padding = EdgeInsets.zero, this.margin = EdgeInsets.zero, this.width, this.height, this.alignment = Alignment.topLeft});

  final Color color;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final double? width;
  final double? height;
  final Alignment alignment;
}

/// A button. Rendered as a real `Material` + `InkWell` button with ripple and
/// normal Material button semantics.
class UiButton extends UiNode {
  UiButton(this.label, {super.key, this.onPressed, this.color = const Color(0xFF4E7C8C), this.textColor = Colors.white, this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10)});

  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final Color textColor;
  final EdgeInsets padding;
}

/// Renders a [UiNode] tree as a real Flutter widget tree.
///
/// Pass [root] as the top of your game UI. Each node type maps to a genuine
/// Material widget, so buttons ripple, panels pad, and text renders exactly
/// like normal Flutter UI.
class UiLayer extends StatelessWidget {
  const UiLayer({super.key, required this.root});

  final UiNode root;

  @override
  Widget build(BuildContext context) {
    return _buildNode(root);
  }

  Widget _buildNode(UiNode node) {
    if (node is UiText) {
      return Text(node.text, style: node.style);
    }
    if (node is UiPanel) {
      return Container(
        key: node.key,
        width: node.width,
        height: node.height,
        alignment: node.alignment,
        margin: node.margin,
        padding: node.padding,
        color: node.color,
        child: _buildChildren(node.children),
      );
    }
    if (node is UiButton) {
      return Material(
        key: node.key,
        color: node.color,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: node.onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: node.padding,
            child: Text(node.label, style: TextStyle(color: node.textColor, fontWeight: FontWeight.w600)),
          ),
        ),
      );
    }
    // Unknown node types are ignored; children are still rendered.
    return _buildChildren(node.children);
  }

  Widget _buildChildren(List<UiNode> children) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final child in children) _buildNode(child),
      ],
    );
  }
}
