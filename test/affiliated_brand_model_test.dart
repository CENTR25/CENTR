import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/models/affiliated_brand_model.dart';

void main() {
  test('global brand has no trainerId and is not trainer-private', () {
    final b = AffiliatedBrand.fromJson({'id': 'b1', 'name': 'PRGS'});
    expect(b.trainerId, isNull);
    expect(b.isTrainerPrivate, isFalse);
  });

  test('trainer-private brand parses trainer_id and survives copyWith', () {
    final b = AffiliatedBrand.fromJson({
      'id': 'b2',
      'name': 'Mi marca',
      'trainer_id': 'tr-1',
      'discount_label': '10% OFF',
    });
    expect(b.trainerId, 'tr-1');
    expect(b.isTrainerPrivate, isTrue);
    expect(b.copyWith(name: 'Otra').trainerId, 'tr-1');
  });
}
