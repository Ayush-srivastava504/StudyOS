/// What the student may do. v1.0 ships [FreeEntitlements] only; there is no purchase UI
/// until Google Play Billing is integrated and tested.
abstract class Entitlements {
  bool get isPremium;
  int get maxSubjects;
  int get maxDecks;
  int get maxPdfs;

  /// Days of history shown in analytics.
  int get analyticsDays;
  bool get showAds;
}

class FreeEntitlements implements Entitlements {
  const FreeEntitlements();
  @override
  bool get isPremium => false;
  @override
  int get maxSubjects => 8;
  @override
  int get maxDecks => 20;
  @override
  int get maxPdfs => 10;
  @override
  int get analyticsDays => 30;
  @override
  bool get showAds => true;
}

class LimitReached implements Exception {
  LimitReached(this.message);
  final String message;
  @override
  String toString() => message;
}
