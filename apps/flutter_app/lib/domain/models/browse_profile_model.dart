/// Hand-written (no code generation) model for the Browse grid.
///
/// Deliberately separate from `User` (domain/models/user_model.dart), which
/// is a Freezed class -- editing it would require regenerating
/// user_model.freezed.dart / user_model.g.dart, which this environment can't
/// do. Browse only needs a small subset of fields anyway (plus distanceKm
/// and lastActiveAt, which the Discover swipe card doesn't use today).
class BrowseProfile {
  final String id;
  final String name;
  final List<String> photoUrls;
  final double? distanceKm;
  final DateTime? lastActiveAt;

  const BrowseProfile({
    required this.id,
    required this.name,
    required this.photoUrls,
    this.distanceKm,
    this.lastActiveAt,
  });

  factory BrowseProfile.fromJson(Map<String, dynamic> json) {
    final rawPhotos = json['photoUrls'];
    final photoUrls = (rawPhotos is List ? rawPhotos : const <dynamic>[])
        .map((p) => p.toString())
        .toList();

    final rawDistance = json['distanceKm'];
    final distanceKm = rawDistance == null ? null : (rawDistance as num).toDouble();

    final rawLastActive = json['lastActiveAt'];
    final lastActiveAt = (rawLastActive is String && rawLastActive.isNotEmpty)
        ? DateTime.tryParse(rawLastActive)
        : null;

    return BrowseProfile(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      photoUrls: photoUrls,
      distanceKm: distanceKm,
      lastActiveAt: lastActiveAt,
    );
  }

  /// Treated as "recently active" for the tile's indicator dot.
  bool get isRecentlyActive {
    final at = lastActiveAt;
    if (at == null) return false;
    return DateTime.now().toUtc().difference(at.toUtc()) <= const Duration(minutes: 15);
  }
}
