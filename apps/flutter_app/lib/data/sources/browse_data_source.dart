import 'package:dio/dio.dart';
import '../../domain/models/browse_profile_model.dart';
import '../../core/constants/api_constants.dart';
import '../../core/network/api_exception.dart';

abstract class BrowseDataSource {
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

class BrowsePage {
  final List<BrowseProfile> profiles;
  final String? nextCursor;
  final int limit;

  const BrowsePage({
    required this.profiles,
    required this.nextCursor,
    required this.limit,
  });
}

class BrowseDataSourceImpl implements BrowseDataSource {
  final Dio dio;

  BrowseDataSourceImpl(this.dio);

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
  }) async {
    if (actorUserId.trim().isEmpty) {
      throw ApiException(
        message: 'Your session is not ready. Please sign in again.',
        statusCode: 401,
        kind: ApiErrorKind.unauthorized,
      );
    }

    try {
      final response = await dio.post(
        ApiConstants.browseProfiles,
        data: {
          'userId': actorUserId,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          'limit': limit,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
          'distanceKm': distanceKm,
          'minAge': minAge,
          'maxAge': maxAge,
        },
      );

      final raw = response.data['profiles'];
      final profiles = (raw is List ? raw : const <dynamic>[])
          .map((p) => BrowseProfile.fromJson(Map<String, dynamic>.from(p as Map)))
          .toList();

      return BrowsePage(
        profiles: profiles,
        nextCursor: response.data['nextCursor'] as String?,
        limit: (response.data['limit'] as num?)?.toInt() ?? limit,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
