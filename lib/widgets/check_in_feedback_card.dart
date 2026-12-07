import 'package:flutter/material.dart';
import '../core/theme/theme_redesign.dart';

/// "Feedback de tu entrenador" card shown over a check-in photo in the viewers
/// (student history and grid). Scrolls when the feedback is long.
class CheckInFeedbackCard extends StatelessWidget {
  final String feedback;
  const CheckInFeedbackCard({super.key, required this.feedback});

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.3;
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxH),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RedesignColors.primario900.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(RedesignRadius.banner + 5),
        border: Border.all(
          color: RedesignColors.secundario300.withValues(alpha: 0.35),
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              children: [
                Icon(Icons.chat_bubble_outline_rounded,
                    size: 16, color: RedesignColors.secundario300),
                SizedBox(width: 6),
                Text(
                  'Feedback de tu entrenador',
                  style: TextStyle(
                    color: RedesignColors.secundario300,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'Metropolis',
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              feedback,
              style: const TextStyle(
                color: RedesignColors.primario50,
                fontSize: 14,
                height: 1.35,
                fontWeight: FontWeight.w400,
                fontFamily: 'Metropolis',
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
