import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';
import 'gym_student_detail_screen.dart';

/// Gym Alumnos — every student of the gym's profes, searchable and filterable
/// by profe. Tap opens the read-only student view (with "Cambiar profe").
class GymStudentsView extends ConsumerStatefulWidget {
  const GymStudentsView({super.key});

  @override
  ConsumerState<GymStudentsView> createState() => _GymStudentsViewState();
}

class _GymStudentsViewState extends ConsumerState<GymStudentsView> {
  final _search = TextEditingController();
  String _query = '';
  String? _trainerId; // null = todos

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studentsAsync = ref.watch(gymStudentsProvider);
    final trainers = ref.watch(gymTrainersProvider).valueOrNull ?? const [];

    return RefreshIndicator(
      color: RedesignColors.actionPrimary,
      backgroundColor: RedesignColors.primario800,
      onRefresh: () async {
        ref.invalidate(gymStudentsProvider);
        await ref.read(gymStudentsProvider.future);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AdminGradientHeader(title: 'Alumnos'),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 130),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _search,
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    style: RedesignType.bodySm
                        .copyWith(color: RedesignColors.primario50),
                    decoration: const InputDecoration(
                      hintText: 'Buscar alumno',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  if (trainers.length > 1) ...[
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        AdminFilterChip(
                          label: 'Todos',
                          active: _trainerId == null,
                          onTap: () => setState(() => _trainerId = null),
                        ),
                        for (final t in trainers) ...[
                          const SizedBox(width: 8),
                          AdminFilterChip(
                            label: (t['name'] ?? 'Profe').toString(),
                            active: _trainerId == t['id'],
                            onTap: () => setState(
                                () => _trainerId = t['id'].toString()),
                          ),
                        ],
                      ]),
                    ),
                  ],
                  const SizedBox(height: 16),
                  studentsAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (e, _) => Text('Error: $e',
                        style: const TextStyle(color: RedesignColors.danger)),
                    data: (students) {
                      final list = students.where((s) {
                        if (_trainerId != null && s['trainer_id'] != _trainerId) {
                          return false;
                        }
                        return _query.isEmpty ||
                            (s['name'] ?? '')
                                .toString()
                                .toLowerCase()
                                .contains(_query);
                      }).toList();
                      if (list.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: Text(
                              students.isEmpty
                                  ? 'Todavía no hay alumnos. Tus profes los '
                                      'invitan desde su cuenta.'
                                  : 'Sin resultados.',
                              textAlign: TextAlign.center,
                              style: RedesignType.bodySm.copyWith(
                                  color: RedesignColors.primario300),
                            ),
                          ),
                        );
                      }
                      return Column(children: [
                        for (final s in list) _StudentCard(student: s),
                      ]);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudentCard extends StatelessWidget {
  final Map<String, dynamic> student;
  const _StudentCard({required this.student});

  @override
  Widget build(BuildContext context) {
    final name = (student['name'] ?? 'Alumno').toString();
    final avatar = student['avatar_url']?.toString();
    final trainer = ((student['trainers'] as Map?)?['name'] ?? '').toString();
    final blocked = student['access_blocked'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AdminCard(
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                GymStudentDetailScreen(athleteId: student['id'].toString()),
          ),
        ),
        child: Row(children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: RedesignColors.primario700,
            backgroundImage: (avatar != null && avatar.isNotEmpty)
                ? NetworkImage(avatar)
                : null,
            child: (avatar == null || avatar.isEmpty)
                ? Text(name.trim().isEmpty ? 'A' : name.trim()[0].toUpperCase(),
                    style: const TextStyle(
                        color: RedesignColors.primario50,
                        fontWeight: FontWeight.w700))
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Profe: $trainer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RedesignType.label
                        .copyWith(color: RedesignColors.primario300)),
              ],
            ),
          ),
          if (blocked)
            const AdminStatusPill(
                label: 'Bloqueado', color: RedesignColors.danger),
          const Icon(Icons.chevron_right_rounded,
              color: RedesignColors.primario400, size: 20),
        ]),
      ),
    );
  }
}
