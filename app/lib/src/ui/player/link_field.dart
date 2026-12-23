import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';

/// Takes the link to a video.
class LinkField extends StatelessWidget {
  final ValueChanged<String> onOpen;
  final VoidCallback onClose;
  const LinkField({super.key, required this.onOpen, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: TextField(
            autofocus: true,
            decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), hintText: l10n.linkHint),
            onSubmitted: (link) {
              onClose();
              if (link.trim() case final address when address.isNotEmpty) onOpen(address);
            },
          ),
        ),
        IconButton(
          onPressed: onClose,
          icon: Icon(Icons.close, semanticLabel: l10n.close),
        ),
      ],
    );
  }
}
