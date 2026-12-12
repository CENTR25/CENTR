import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/theme_redesign.dart';
import '../../widgets/desktop_frame.dart';
import '../../widgets/check_in_feedback_card.dart';
import '../../widgets/check_in_photo.dart';
import '../../services/student_service.dart';
import '../trainer/check_in_comparison_screen.dart' show CheckInGridSheet;

class StudentCheckInHistoryScreen extends ConsumerWidget {
  const StudentCheckInHistoryScreen({super.key});

  void _openGrid(BuildContext context, List<Map<String, dynamic>> checkIns) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Theme(
        data: RedesignTheme.theme,
        child: CheckInGridSheet(checkIns: checkIns, showTrainerFeedback: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(myCheckInsProvider);

    // Resolve loaded check-ins for the AppBar action (null while loading).
    final loadedCheckIns = historyAsync.valueOrNull;
    final hasPhotos = loadedCheckIns != null && loadedCheckIns.isNotEmpty;

    return Scaffold(
      backgroundColor: RedesignColors.background,
      appBar: AppBar(
        title: const Text('Mis Check-ins'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (hasPhotos)
            IconButton(
              icon: const Icon(Icons.grid_view_rounded),
              tooltip: 'Expandir',
              onPressed: () => _openGrid(context, loadedCheckIns),
            ),
        ],
      ),
      body: historyAsync.when(
        data: (checkIns) {
          if (checkIns.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(32),
                    decoration: BoxDecoration(
                      color: RedesignColors.primario700,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.05),
                      ),
                    ),
                    child: Icon(
                      Icons.photo_camera_rounded,
                      size: 64,
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Aún no tienes check-ins',
                    style: TextStyle(
                      color: RedesignColors.primario300,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tus fotos de progreso aparecerán aquí',
                    style: TextStyle(
                      color: RedesignColors.primario300.withValues(alpha: 0.5),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
            itemCount: checkIns.length,
            itemBuilder: (context, index) {
              return _CheckInCard(checkIn: checkIns[index]);
            },
          );
        },
        loading: () => const Center(
          child: CircularProgressIndicator(color: RedesignColors.actionPrimary),
        ),
        error: (e, _) => Center(
          child: Text(
            'Error al cargar: $e',
            style: const TextStyle(color: RedesignColors.danger),
          ),
        ),
      ),
    );
  }
}

class _CheckInCard extends StatelessWidget {
  final Map<String, dynamic> checkIn;

  const _CheckInCard({required this.checkIn});

  @override
  Widget build(BuildContext context) {
    // Prefer trainer-assigned date if set, otherwise show submission date.
    final assignedRaw = checkIn['assigned_date'] as String?;
    final createdAt = DateTime.parse(checkIn['created_at'] as String).toLocal();
    final displayDate = assignedRaw != null
        ? (DateTime.tryParse(assignedRaw) ?? createdAt)
        : createdAt;
    final comment = checkIn['comment'] as String?;
    final feedback = (checkIn['trainer_feedback'] as String?)?.trim();
    final hasFeedback = feedback != null && feedback.isNotEmpty;

    // photo_urls is a jsonb array; fall back to single photo_url for older rows
    final rawUrls = checkIn['photo_urls'];
    final List<String> photoUrls;
    if (rawUrls is List && rawUrls.isNotEmpty) {
      photoUrls = rawUrls.map((u) => u.toString()).toList();
    } else {
      final single = checkIn['photo_url'] as String?;
      photoUrls = single != null ? [single] : [];
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Date + photo count header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${displayDate.day.toString().padLeft(2, '0')}/'
                  '${displayDate.month.toString().padLeft(2, '0')}/'
                  '${displayDate.year}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                if (photoUrls.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: RedesignColors.actionPrimary.withValues(
                        alpha: 0.15,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: RedesignColors.actionPrimary.withValues(
                          alpha: 0.3,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.photo_rounded,
                          size: 12,
                          color: RedesignColors.actionPrimary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${photoUrls.length} foto${photoUrls.length == 1 ? '' : 's'}',
                          style: const TextStyle(
                            color: RedesignColors.actionPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),

            if (hasFeedback) ...[
              const SizedBox(height: 10),
              const Row(
                children: [
                  Icon(Icons.chat_bubble_rounded,
                      size: 14, color: RedesignColors.secundario300),
                  SizedBox(width: 6),
                  Text(
                    'Feedback de tu entrenador',
                    style: TextStyle(
                      color: RedesignColors.secundario300,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],

            if (comment != null && comment.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                comment,
                style: TextStyle(
                  color: RedesignColors.primario300,
                  fontSize: 13,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],

            if (photoUrls.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 90,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: photoUrls.length,
                  itemBuilder: (context, i) {
                    return GestureDetector(
                      onTap: () => _openPhotoViewer(
                        context,
                        photoUrls,
                        i,
                        hasFeedback ? feedback : null,
                      ),
                      child: Container(
                        width: 90,
                        margin: EdgeInsets.only(
                          right: i < photoUrls.length - 1 ? 10 : 0,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: RedesignColors.primario800,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: CheckInPhoto(url: photoUrls[i], cacheWidth: 300),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _openPhotoViewer(
    BuildContext context,
    List<String> urls,
    int initialIndex,
    String? feedback,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Theme(
          data: RedesignTheme.theme,
          child: CheckInPhotoViewerScreen(
            urls: urls,
            initialIndex: initialIndex,
            feedback: feedback,
          ),
        ),
      ),
    );
  }
}

/// Full-screen swipeable photo viewer. Shared by student history and trainer
/// gallery (exported so trainer screens can reuse it).
class CheckInPhotoViewerScreen extends StatefulWidget {
  final List<String> urls;
  final int initialIndex;

  /// Trainer feedback for this check-in; shown over the photo when present.
  final String? feedback;

  const CheckInPhotoViewerScreen({
    super.key,
    required this.urls,
    required this.initialIndex,
    this.feedback,
  });

  @override
  State<CheckInPhotoViewerScreen> createState() =>
      _CheckInPhotoViewerScreenState();
}

class _CheckInPhotoViewerScreenState extends State<CheckInPhotoViewerScreen> {
  late final PageController _controller;
  late int _current;

  @override
  void initState() {
    super.initState();
    _current = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          '${_current + 1} / ${widget.urls.length}',
          style: const TextStyle(fontSize: 14, color: Colors.white70),
        ),
      ),
      body: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            scrollBehavior: const MouseDragScrollBehavior(),
            itemCount: widget.urls.length,
            onPageChanged: (i) => setState(() => _current = i),
            itemBuilder: (context, i) {
              return InteractiveViewer(
                child: Center(
                  child: CheckInPhoto(
                    url: widget.urls[i],
                    fit: BoxFit.contain,
                    errorIconSize: 64,
                  ),
                ),
              );
            },
          ),
          DesktopPagerArrows(
            controller: _controller,
            count: widget.urls.length,
            current: _current,
          ),
          if (widget.feedback != null && widget.feedback!.trim().isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: CheckInFeedbackCard(feedback: widget.feedback!.trim()),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
