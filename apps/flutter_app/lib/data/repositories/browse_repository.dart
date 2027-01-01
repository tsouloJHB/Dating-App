import '../sources/browse_data_source.dart';

abstract class BrowseRepository {
  Future<BrowsePage> getProfilesForBrowse({
    required String actorUserId,
    double? latitude,
    double? longitude,
    required int distanceKm,
    required int minAge,
    required int maxAge,
    required int limit,
    String? cursor,
  });
}

class BrowseRepositoryImpl implements BrowseRepository {
  final BrowseDataSource dataSource;

  BrowseRepositoryImpl(this.dataSource);

  @override
  Future<BrowsePage> getProfilesForBrowse({
    required String actorUserId,
    double? latitude,
    double? longitude,
    required int distanceKm,
    required int minAge,
    required int maxAge,
    required int limit,
    String? cursor,
  }) {
    return dataSource.getProfilesForBrowse(
      actorUserId: actorUserId,
      latitude: latitude,
      longitude: longitude,
      distanceKm: distanceKm,
      minAge: minAge,
      maxAge: maxAge,
      limit: limit,
      cursor: cursor,
    );
  }
}
