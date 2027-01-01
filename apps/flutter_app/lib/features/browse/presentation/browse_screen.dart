import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../../domain/models/browse_profile_model.dart';
import '../../auth/auth_provider.dart';
import '../../discover/discover_provider.dart';
import '../browse_provider.dart';

/// Tiled, lazily-scrolling "browse everyone nearby" grid -- a companion to
/// the one-at-a-time swipe Discover screen. Shares Discover's location and
/// distance/age filters (discoverStateProvider) so changing them anywhere
/// updates this screen too, without needing its own filter UI.
class BrowseScreen extends ConsumerStatefulWidget {
  const BrowseScreen({super.key});

  @override
  ConsumerState<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends ConsumerState<BrowseScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    Future.microtask(_bootstrap);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 600) {
      _loadMoreIfNeeded();
    }
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    final discoverState = ref.read(discoverStateProvider);
    if (discoverState.latitude == null || discoverState.longitude == null) {
      await ref.read(discoverLocationProvider.notifier).refresh(syncToBackend: true);
      if (!mounted) return;
      final locationState = ref.read(discoverLocationProvider);
      ref.read(discoverStateProvider.notifier).updateLocation(
            latitude: locationState.latitude,
            longitude: locationState.longitude,
          );
    }
    if (!mounted) return;
    await _loadProfiles();
  }

  Future<void> _loadProfiles({bool append = false}) async {
    final auth = ref.read(authStateProvider);
    final discoverState = ref.read(discoverStateProvider);
    await ref.read(browseStateProvider.notifier).fetchProfiles(
          actorUserId: auth.user?.id ?? '',
          latitude: discoverState.latitude,
          longitude: discoverState.longitude,
          distanceKm: discoverState.distanceKm,
          minAge: discoverState.minAge,
          maxAge: discoverState.maxAge,
          append: append,
        );
  }

  Future<void> _loadMoreIfNeeded() async {
    final browseState = ref.read(browseStateProvider);
    if (browseState.isLoading || browseState.isLoadingMore || !browseState.hasMore) {
      return;
    }
    await _loadProfiles(append: true);
  }

  Future<void> _refresh() async {
    await ref.read(discoverLocationProvider.notifier).refresh(syncToBackend: true);
    if (!mounted) return;
    final locationState = ref.read(discoverLocationProvider);
    ref.read(discoverStateProvider.notifier).updateLocation(
          latitude: locationState.latitude,
          longitude: locationState.longitude,
        );
    await _loadProfiles();
  }

  @override
  Widget build(BuildContext context) {
    // Discover is kept alive in the bottom nav's IndexedStack, same as this
    // screen -- so filter changes made anywhere (Discover's own filter
    // sheet, or profile settings) won't trigger a rebuild here on their
    // own. Listen for them explicitly and refetch when they change.
    ref.listen<DiscoverState>(discoverStateProvider, (previous, next) {
      final changed = previous == null ||
          previous.distanceKm != next.distanceKm ||
          previous.minAge != next.minAge ||
          previous.maxAge != next.maxAge ||
          previous.latitude != next.latitude ||
          previous.longitude != next.longitude;
      if (changed) {
        _loadProfiles();
      }
    });

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final textColor =
        isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final primaryRed =
        isDark ? AppColors.darkPrimaryAction : AppColors.lightPrimaryAction;
    final surfaceColor = isDark ? AppColors.darkSurface : AppColors.lightSurface;

    final browseState = ref.watch(browseStateProvider);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        title: Row(
          children: [
            const AppBrandLogo(size: 30, borderRadius: 9),
            const SizedBox(width: 12),
            Text(
              'Browse',
              style: TextStyle(color: textColor, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
      body: browseState.isLoading
          ? Center(child: CircularProgressIndicator(color: primaryRed))
          : browseState.error != null && browseState.profiles.isEmpty
              ? _BrowseErrorView(
                  message: browseState.error!,
                  onRetry: _loadProfiles,
                  textColor: textColor,
                  primaryRed: primaryRed,
                )
              : browseState.profiles.isEmpty
                  ? _BrowseEmptyState(textColor: textColor, onRefresh: _refresh)
                  : RefreshIndicator(
                      color: primaryRed,
                      onRefresh: _refresh,
                      child: GridView.builder(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          12 + MediaQuery.of(context).padding.bottom,
                        ),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.74,
                        ),
                        itemCount: browseState.profiles.length +
                            (browseState.isLoadingMore ? 2 : 0),
                        itemBuilder: (context, index) {
                          if (index >= browseState.profiles.length) {
                            return Container(
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Center(
                                child: CircularProgressIndicator(
                                  color: primaryRed,
                                  strokeWidth: 2,
                                ),
                              ),
                            );
                          }
                          final p = browseState.profiles[index];
                          return _BrowseTile(
                            profile: p,
                            surfaceColor: surfaceColor,
                            onTap: () => context.push('/profile/${p.id}'),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _BrowseTile extends StatelessWidget {
  const _BrowseTile({
    required this.profile,
    required this.surfaceColor,
    required this.onTap,
  });

  final BrowseProfile profile;
  final Color surfaceColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final photo = profile.photoUrls.isNotEmpty ? profile.photoUrls.first : null;

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: surfaceColor),
            if (photo != null)
              CachedNetworkImage(
                imageUrl: photo,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: surfaceColor),
                errorWidget: (_, __, ___) => Container(color: surfaceColor),
              )
            else
              Center(
                child: Icon(
                  Icons.person,
                  size: 48,
                  color: Colors.white.withOpacity(0.3),
                ),
              ),
            // Gradient so the distance badge stays legible on light photos.
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 56,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xAA000000), Colors.transparent],
                  ),
                ),
              ),
            ),
            if (profile.distanceKm != null)
              Positioned(
                left: 10,
                bottom: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.45),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.near_me_outlined,
                          color: Colors.white, size: 12),
                      const SizedBox(width: 4),
                      Text(
                        '${profile.distanceKm!.round()} km',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (profile.isRecentlyActive)
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF34C759),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BrowseErrorView extends StatelessWidget {
  const _BrowseErrorView({
    required this.message,
    required this.onRetry,
    required this.textColor,
    required this.primaryRed,
  });

  final String message;
  final Future<void> Function() onRetry;
  final Color textColor;
  final Color primaryRed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: textColor.withOpacity(0.7)),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(backgroundColor: primaryRed),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrowseEmptyState extends StatelessWidget {
  const _BrowseEmptyState({required this.textColor, required this.onRefresh});

  final Color textColor;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'No one nearby yet. Try widening your distance in the Discover filters.',
              textAlign: TextAlign.center,
              style: TextStyle(color: textColor.withOpacity(0.6)),
            ),
            const SizedBox(height: 16),
            TextButton(onPressed: onRefresh, child: const Text('Refresh')),
          ],
        ),
      ),
    );
  }
}
