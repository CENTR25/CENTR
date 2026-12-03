import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/models/message_model.dart';

Message msg(String type, {int ageDays = 0, DateTime? purged}) => Message(
      id: '1',
      athleteId: 'a',
      senderRole: 'student',
      body: '',
      createdAt: DateTime.now().subtract(Duration(days: ageDays)),
      attachmentType: type,
      attachmentPath: 'a/x.$type',
      attachmentPurgedAt: purged,
    );

void main() {
  test('fresh photo/video is not expired', () {
    expect(msg('image').isMediaExpired, isFalse);
    expect(msg('video', ageDays: 29).isMediaExpired, isFalse);
  });
  test('photo/video older than 30 days is expired before the job runs', () {
    expect(msg('image', ageDays: 31).isMediaExpired, isTrue);
    expect(msg('video', ageDays: 31).isMediaExpired, isTrue);
  });
  test('purged stamp expires it regardless of age', () {
    expect(msg('video', purged: DateTime.now()).isMediaExpired, isTrue);
  });
  test('voice notes never expire', () {
    expect(msg('audio', ageDays: 90).isMediaExpired, isFalse);
  });
  test('video preview text', () {
    expect(Message.preview('', 'video'), '🎥 Video');
  });
}
