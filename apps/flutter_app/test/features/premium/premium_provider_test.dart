import 'package:casualmeets/data/repositories/premium_repository.dart';
import 'package:casualmeets/domain/models/subscription_model.dart';
import 'package:casualmeets/features/premium/premium_provider.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingPremiumRepository implements PremiumRepository {
  _FailingPremiumRepository(this.failure);

  final Exception failure;

  @override
  Future<Subscription> createSubscription(
    String googlePlaySubscriptionId, {
    String platform = 'dev',
  }) {
    return Future<Subscription>.error(failure);
  }

  @override
  Future<Subscription> getSubscriptionStatus() => throw UnimplementedError();

  @override
  Future<Subscription> cancelSubscription() => throw UnimplementedError();
}

void main() {
  test('createSubscription preserves and rethrows verification failures',
      () async {
    final failure = Exception('Google Play verification failed');
    final notifier = PremiumNotifier(_FailingPremiumRepository(failure));
    addTearDown(notifier.dispose);

    await expectLater(
      notifier.createSubscription('purchase-token', platform: 'android'),
      throwsA(same(failure)),
    );

    expect(notifier.state.isLoading, isFalse);
    expect(notifier.state.error, contains('Google Play verification failed'));
    expect(notifier.state.subscription, isNull);
  });
}
