import 'package:flutter/material.dart';

import '../core/theme/theme_redesign.dart';

/// Plan-note text clamped to [collapsedLines] with a "Ver más / Ver menos"
/// toggle. The toggle only appears when the text actually overflows. Shared by
/// the student and trainer meal plan screens.
class CollapsibleNoteText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final int collapsedLines;

  const CollapsibleNoteText({
    super.key,
    required this.text,
    required this.style,
    this.collapsedLines = 3,
  });

  @override
  State<CollapsibleNoteText> createState() => _CollapsibleNoteTextState();
}

class _CollapsibleNoteTextState extends State<CollapsibleNoteText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: widget.collapsedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.text,
              style: widget.style,
              maxLines: _expanded ? null : widget.collapsedLines,
              overflow: _expanded
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
            ),
            if (overflows)
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _expanded ? 'Ver menos' : 'Ver más',
                    style: const TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.secundario300,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
