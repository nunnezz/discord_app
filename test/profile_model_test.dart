import 'package:cord_app/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile model limits display names to ten user-perceived characters',
      () {
    final profile = Profile.fromMap({
      'id': 'user-id',
      'username': 'cord_user',
      'display_name': '123456789👩🏽‍💻x',
    });

    expect(profile.displayName, '123456789👩🏽‍💻');
  });

  test('profile updates limit names created outside the editor', () {
    const profile = Profile(
      id: 'user-id',
      username: 'cord_user',
      displayName: '12345678901',
      statusMessage: '',
      bio: '',
    );

    expect(profile.toUpdateMap()['display_name'], '1234567890');
  });
}
