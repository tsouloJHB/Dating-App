import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/network/dio_provider.dart';
import '../../data/repositories/browse_repository.dart';
import '../../data/sources/browse_data_source.dart';
import '../../domain/models/browse_profile_model.dart';

final browseDataSourceProvider = Provider((ref) {
  final dio = ref.watch(dioProvider).maybeWhen(
        data: (dio) => dio,
        orElse: () => throw Exception('Dio not initialized'),
      );
  return BrowseDataSourceImpl(dio);
});

final browseRepositoryProvider = Provider((ref) {
  final dataSource = ref.watch(browseDataSourceProvider);
  return BrowseRepositoryImpl(dataSource);
});

final browseStateProvider =
    StateNotifierProvider<BrowseNotifier, BrowseState>((ref) {
  final repository = ref.watch(browseRepositoryProvider);
  return BrowseNotifier(repository);
});

class BrowseState {
  final List<BrowseProfile> profiles;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final String? nextCursor;
  final bool hasMore;

  BrowseState({
    this.profiles = const [],
    this.isLoading = true,
    this.isLoadingMore = false,
    this.error,
    this.nextCursor,
    this.hasMore = true,
  });

  BrowseState copyWith({
    List<BrowseProfile>? profiles,
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    String? nextCursor,
    bool? hasMore,
    bool clearError = false,
  }) {
    return BrowseState(
      profiles: profiles ?? this.profiles,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
      nextCursor: nextCursor ?? this.nextCursor,
      hasMore: hasMore ?? this.hasMore,
    );
  }
}

class BrowseNotifier extends StateNotifier<BrowseState> {
  final BrowseRepository repository;

  BrowseNotifier(this.repository) : super(BrowseState());

  Future<void> fetchProfiles({
    required String actorUserId,
    double? latitude,
    double? longitude,
    required int distanceKm,
    required int minAge,
    required int maxAge,
    bool append = false,
  }) async {
    if (append) {
      if (state.isLoadingMore || !state.hasMore) return;
      state = state.copyWith(isLoadingMore: true, clearError: true);
    } else {
      state = state.copyWith(isLoading: true, clearError: true);
    }

    try {
      final page = await repository.getProfilesForBrowse(
        actorUserId: actorUserId,
        latitude: latitude,
        longitude: longitude,
        distanceKm: distanceKm,
        minAge: minAge,
        maxAge: maxAge,
        limit: 8,
        cursor: append ? state.nextCursor : null,
      );

      final newProfiles =
          page.profiles.where((p) => p.id != actorUserId).toList();
      final merged = append ? [...state.profiles, ...newProfiles] : newProfiles;

      state = state.copyWith(
        profiles: merged,
        isLoading: false,
        isLoadingMore: false,
        nextCursor: page.nextCursor,
        hasMore: page.nextCursor != null && page.profiles.length >= 8,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        isLoadingMore: false,
        error: _friendlyError(e),
      );
    }
  }

  String _friendlyError(Object error) {
    if (error is ApiException) {
      if (error.isNetwork) {
        return 'No internet connection. Check your network and retry.';
      }
      if (error.kind == ApiErrorKind.timeout) {
        return 'Request timed out. Please retry.';
      }
      if (error.isUnauthorized) {
        return 'Your session expired. Please sign in again.';
      }
      if (error.message.trim().isNotEmpty) {
        return error.message;
      }
    }
    final raw = error.toString();
    if (raw.toLowerCase().contains('network')) {
      return 'No internet connection. Check your network and retry.';
    }
    return 'Could not load profiles right now. Please try again.';
  }
}
