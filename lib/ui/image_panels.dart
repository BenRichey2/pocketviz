import 'package:material_ui/material_ui.dart';

import '../viz/display.dart';
import '../viz/displays/image_display.dart';

/// Camera feeds as tiles over the 3D view's top-right corner.
/// Tap a tile to fill the view with it; tap again to shrink it back.
class ImagePanels extends StatefulWidget {
  const ImagePanels({super.key, required this.ctx, required this.displays});
  final VizContext ctx;
  final List<ImageDisplay> displays;

  @override
  State<ImagePanels> createState() => _ImagePanelsState();
}

class _ImagePanelsState extends State<ImagePanels> {
  ImageDisplay? _expanded;

  @override
  Widget build(BuildContext context) {
    final shown = widget.displays.where((d) => d.enabled).toList();
    if (_expanded != null && !shown.contains(_expanded)) _expanded = null;
    if (shown.isEmpty) return const SizedBox.shrink();

    // Rebuild whenever any ROS data arrives (new frames, status changes).
    return ListenableBuilder(
      listenable: widget.ctx,
      builder: (context, _) => LayoutBuilder(builder: (context, box) {
        final expanded = _expanded;
        if (expanded != null) {
          return GestureDetector(
            onTap: () => setState(() => _expanded = null),
            child: ColoredBox(
              color: Colors.black87,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 48, 12, 12),
                child: _ImageTile(display: expanded, fill: true),
              ),
            ),
          );
        }
        final tileWidth = (box.maxWidth * 0.3).clamp(160.0, 360.0);
        return Align(
          alignment: Alignment.topRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.7),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final d in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: tileWidth,
                      child: GestureDetector(
                        onTap: () => setState(() => _expanded = d),
                        child: _ImageTile(display: d),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        );
      }),
    );
  }
}

class _ImageTile extends StatelessWidget {
  const _ImageTile({required this.display, this.fill = false});
  final ImageDisplay display;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final img = display.image;
    final status = display.status;
    final Widget picture = img == null
        ? AspectRatio(
            aspectRatio: 4 / 3,
            child: Center(
              child: Text(
                status ?? 'Waiting for ${display.topic}…',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: status != null ? Theme.of(context).colorScheme.error : Colors.white54,
                    fontSize: 12),
              ),
            ),
          )
        : AspectRatio(
            aspectRatio: img.width / img.height,
            child: RawImage(image: img, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
          );

    final label = Container(
      color: Colors.black54,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        '${display.topic}  ${display.info}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(alignment: Alignment.bottomLeft, children: [
          if (fill) Center(child: picture) else picture,
          Positioned(left: 0, right: 0, bottom: 0, child: label),
        ]),
      ),
    );
  }
}
