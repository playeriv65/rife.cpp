import 'dart:typed_data';

import 'package:flutter/material.dart';

/// The sign of a web site, or a globe as long as none is known.
class SiteSign extends StatelessWidget {
  final Uint8List? icon;
  final double size;
  const SiteSign(this.icon, {super.key, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final globe = Icon(Icons.public, size: size, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: icon == null
            ? globe
            : ClipRRect(
                borderRadius: BorderRadius.circular(size / 5),
                child: Image.memory(
                  icon!,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => globe,
                ),
              ),
      ),
    );
  }
}
