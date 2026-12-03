/// A single chat message in the 1:1 student↔trainer conversation.
class Message {
  final String id;
  final String athleteId;

  /// Who sent it: 'student' or 'trainer'.
  final String senderRole;
  final String body;
  final bool isRead;
  final DateTime createdAt;

  /// 'image' | 'audio' | 'video' | null. The file lives in the private
  /// chat-media bucket at [attachmentPath] (shown via a signed URL).
  final String? attachmentType;
  final String? attachmentPath;
  final int? attachmentDurationMs;

  /// Set by the purge-chat-media job when it deleted the photo/video file.
  final DateTime? attachmentPurgedAt;

  /// Photos and videos are deleted from storage this long after sending.
  static const mediaRetention = Duration(days: 30);

  Message({
    required this.id,
    required this.athleteId,
    required this.senderRole,
    required this.body,
    this.isRead = false,
    required this.createdAt,
    this.attachmentType,
    this.attachmentPath,
    this.attachmentDurationMs,
    this.attachmentPurgedAt,
  });

  bool get isFromTrainer => senderRole == 'trainer';
  bool get isFromStudent => senderRole == 'student';
  bool get isImage => attachmentType == 'image' && attachmentPath != null;
  bool get isAudio => attachmentType == 'audio' && attachmentPath != null;
  bool get isVideo => attachmentType == 'video' && attachmentPath != null;

  /// Photo/video whose file is gone (or due to go): don't request a signed
  /// URL, show an "expired" placeholder. Age covers the gap until the daily
  /// job runs.
  bool get isMediaExpired =>
      (isImage || isVideo) &&
      (attachmentPurgedAt != null ||
          DateTime.now().difference(createdAt) > mediaRetention);

  /// One-line text for inbox rows / notifications.
  static String preview(String? body, String? attachmentType) {
    final text = (body ?? '').trim();
    if (text.isNotEmpty) return text;
    return switch (attachmentType) {
      'image' => '📷 Foto',
      'audio' => '🎤 Nota de voz',
      'video' => '🎥 Video',
      _ => '',
    };
  }

  factory Message.fromJson(Map<String, dynamic> json) {
    String? asStr(Object? v) =>
        v == null ? null : (v is String ? v : v.toString());

    return Message(
      id: json['id']?.toString() ?? '',
      athleteId: asStr(json['athlete_id']) ?? '',
      senderRole: asStr(json['sender_role']) ?? 'student',
      body: asStr(json['body']) ?? '',
      isRead: (json['is_read'] as bool?) ?? false,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      attachmentType: asStr(json['attachment_type']),
      attachmentPath: asStr(json['attachment_path']),
      attachmentDurationMs: (json['attachment_duration_ms'] as num?)?.toInt(),
      attachmentPurgedAt: DateTime.tryParse(
              json['attachment_purged_at']?.toString() ?? ''),
    );
  }
}
