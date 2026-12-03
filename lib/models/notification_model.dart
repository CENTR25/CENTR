import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

/// Notification type
enum NotificationType {
  firstLogin,
  newStudent,
  paymentReceived,
  subscriptionExpiring,
  streakAchievement,
  workoutCompleted,
  checkInSubmitted,
  weightLogged,
  broadcast,
  message,
  planningFinished,
  general;
  
  String get displayName {
    switch (this) {
      case NotificationType.firstLogin:
        return 'Primer Ingreso';
      case NotificationType.newStudent:
        return 'Nuevo Alumno';
      case NotificationType.paymentReceived:
        return 'Pago Recibido';
      case NotificationType.subscriptionExpiring:
        return 'Suscripción por Vencer';
      case NotificationType.streakAchievement:
        return 'Logro de Racha';
      case NotificationType.workoutCompleted:
        return 'Entrenamiento Completado';
      case NotificationType.checkInSubmitted:
        return 'Nuevo Check-in';
      case NotificationType.weightLogged:
        return 'Peso Registrado';
      case NotificationType.broadcast:
        return 'Mensaje del Entrenador';
      case NotificationType.message:
        return 'Mensaje';
      case NotificationType.planningFinished:
        return 'Planificación Finalizada';
      case NotificationType.general:
        return 'General';
    }
  }

  IconData get iconData {
    switch (this) {
      case NotificationType.firstLogin:
        return Icons.login_rounded;
      case NotificationType.newStudent:
        return Icons.person_add_rounded;
      case NotificationType.paymentReceived:
        return Icons.payment_rounded;
      case NotificationType.subscriptionExpiring:
        return Icons.warning_amber_rounded;
      case NotificationType.streakAchievement:
        return Icons.local_fire_department_rounded;
      case NotificationType.workoutCompleted:
        return Icons.fitness_center_rounded;
      case NotificationType.checkInSubmitted:
        return Icons.photo_camera_rounded;
      case NotificationType.weightLogged:
        return Icons.monitor_weight_rounded;
      case NotificationType.broadcast:
        return Icons.campaign_rounded;
      case NotificationType.message:
        return Icons.chat_bubble_rounded;
      case NotificationType.planningFinished:
        return Icons.event_available_rounded;
      case NotificationType.general:
        return Icons.notifications_rounded;
    }
  }

  Color get color {
    switch (this) {
      case NotificationType.firstLogin:
        return AppColors.info;
      case NotificationType.newStudent:
        return AppColors.success;
      case NotificationType.paymentReceived:
        return AppColors.success;
      case NotificationType.subscriptionExpiring:
        return AppColors.warning;
      case NotificationType.streakAchievement:
        return AppColors.accent;
      case NotificationType.workoutCompleted:
        return AppColors.primary;
      case NotificationType.checkInSubmitted:
        return AppColors.info;
      case NotificationType.weightLogged:
        return AppColors.accent;
      case NotificationType.broadcast:
        return AppColors.primaryLight;
      case NotificationType.message:
        return AppColors.info;
      case NotificationType.planningFinished:
        return AppColors.warning;
      case NotificationType.general:
        return AppColors.textLight;
    }
  }
}

/// Notification model
class NotificationModel {
  final String id;
  final String userId; // Recipient
  final NotificationType type;
  final String title;
  final String message;
  final Map<String, dynamic>? data;
  final bool isRead;
  final DateTime createdAt;
  
  const NotificationModel({
    required this.id,
    required this.userId,
    required this.type,
    required this.title,
    required this.message,
    this.data,
    this.isRead = false,
    required this.createdAt,
  });
  
  factory NotificationModel.fromJson(Map<String, dynamic> json) {
    return NotificationModel(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      type: _parseType(json['type'] as String?),
      title: json['title'] as String,
      message: json['message'] as String,
      data: json['data'] as Map<String, dynamic>?,
      isRead: json['is_read'] as bool? ?? false,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
  
  // The DB has both camelCase ('firstLogin') and snake_case ('first_login',
  // 'new_student') type strings from different insert paths. Normalize by
  // dropping underscores + casing so each maps to the right enum (and icon).
  static NotificationType _parseType(String? raw) {
    if (raw == null) return NotificationType.general;
    var normalized = raw.replaceAll('_', '').toLowerCase();
    // Legacy alias from an older check-in insert path.
    if (normalized == 'checkinreceived') normalized = 'checkinsubmitted';
    return NotificationType.values.firstWhere(
      (t) => t.name.toLowerCase() == normalized,
      orElse: () => NotificationType.general,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'type': type.name,
      'title': title,
      'message': message,
      'data': data,
      'is_read': isRead,
      'created_at': createdAt.toIso8601String(),
    };
  }
}
