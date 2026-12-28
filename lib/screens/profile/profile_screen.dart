import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shimmer/shimmer.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/insufficient_coins_exception.dart';
import '../../models/post.dart';
import '../../models/series.dart';
import '../../models/user_profile.dart';
import '../../services/discover_spotlight_service.dart';
import '../../services/donation_service.dart';
import '../../services/moderation_service.dart';
import '../../services/post_service.dart';
import '../../services/profile_service.dart';
import '../../services/messaging_service.dart';
import '../../services/series_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/coin_badge.dart';
import '../../widgets/guest_gate.dart';
import '../../widgets/insufficient_coins_sheet.dart';
import '../../widgets/report_sheet.dart';
import '../../widgets/retryable_network_image.dart';
import '../settings_screen.dart';
import '../post/series_detail_screen.dart';
import '../wallet_screen.dart';
import '../wallet/donate_screen.dart';
import 'edit_profile.dart';
import '../messages/chat_screen.dart';
import '../post/viyo_post_viewer.dart';
import '../post/post_detail_screen.dart';
import '../../widgets/web_ad_card.dart';
import '../../widgets/wide_layout.dart';

class ProfileScreen extends StatefulWidget {
  final String? userId;
  const ProfileScreen({super.key, this.userId});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile? _profile;
  List<Post> _posts = [];
  List<Series> _series = [];
  int _followers = 0;
  int _following = 0;
  bool _isFollowing = false;
  bool _loading = true;
  int _tab = 0;

  bool _isSpotlighted = false;
  bool _spotlighting = false;
  String? _spotlightError;

  bool _isBlocked = false;
  String? _loadError;

  // Real-money donations (NardoPay, web only), shown when the server says they're open.
  bool _donationsOpen = false;

  bool get _isOwnProfile =>
      widget.userId == null || widget.userId == SupabaseService.currentUserId;

  // Views aren't tracked per-profile anywhere server-side — this is just
  // the sum of view_count across the posts already loaded for this
  // profile, the same total a creator would get by adding up every
  // post's own view count by hand.
  int get _totalViews => _posts.fold(0, (sum, p) => sum + p.viewCount);

  @override
  void initState() {
    super.initState();
    _load();
    if (kIsWeb && !_isOwnProfile) {
      const DonationApi().available().then((open) {
        if (mounted) setState(() => _donationsOpen = open);
      });
    }
  }

  Future<void> _load() async {
    final targetId = widget.userId ?? SupabaseService.currentUserId;
    if (targetId == null) {
      // No session at all (shouldn't normally happen — main.dart starts
      // an anonymous session before HomeShell ever mounts) — surface it
      // instead of leaving the screen on its skeleton forever.
      if (mounted) setState(() { _loading = false; _loadError = 'Not signed in.'; });
      return;
    }
    if (mounted) setState(() { _loading = true; _loadError = null; });

    try {
      final profile = await ProfileService.getProfile(targetId);
      final posts = _isOwnProfile
          ? await PostService.getUserPosts(targetId)
          : await PostService.getPublicUserPosts(targetId);
      final followers = await ProfileService.getFollowerCount(targetId);
      final following = await ProfileService.getFollowingCount(targetId);
      final series = await SeriesService.getUserSeries(targetId).catchError((_) => <Series>[]);

      var followingMe = false;
      var blocked = false;
      final myId = SupabaseService.currentUserId;
      if (!_isOwnProfile && myId != null) {
        followingMe = await ProfileService.isFollowing(myId, targetId);
        try {
          blocked = await ModerationService.isBlocked(myId, targetId);
        } catch (_) {
          // Best-effort — the profile screen shouldn't fail to load over this.
        }
      }

      var isSpotlighted = false;
      if (_isOwnProfile) {
        try {
          final spotlighted = await DiscoverSpotlightService.getActiveSpotlightIds();
          isSpotlighted = spotlighted.contains(targetId);
        } catch (_) {
          // Best-effort — the profile screen shouldn't fail to load over this.
        }
      }

      if (!mounted) return;
      setState(() {
        _profile = profile;
        _posts = posts;
        _series = series;
        _followers = followers;
        _following = following;
        _isFollowing = followingMe;
        _isSpotlighted = isSpotlighted;
        _isBlocked = blocked;
        _loading = false;
      });
    } catch (e) {
      // Without this, any failure above (e.g. a query joining a table
      // that doesn't exist yet) left _loading stuck at true forever —
      // the screen just sat on its skeleton with no way out.
      debugPrint('ProfileScreen load failed: $e');
      if (mounted) setState(() { _loading = false; _loadError = '$e'; });
    }
  }

  Future<void> _toggleBlock() async {
    final myId = SupabaseService.currentUserId;
    final targetId = widget.userId;
    if (myId == null || targetId == null) return;

    if (_isBlocked) {
      await ModerationService.unblockUser(myId, targetId);
      if (mounted) setState(() => _isBlocked = false);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block @${_profile?.username ?? 'user'}?'),
        content: const Text(
          "You won't see their posts in your feed or Discover, and they won't see yours.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Block')),
        ],
      ),
    );
    if (confirmed != true) return;

    await ModerationService.blockUser(myId, targetId);
    if (mounted) setState(() => _isBlocked = true);
  }

  Future<void> _spotlightMe() async {
    if (_spotlighting || _isSpotlighted) return;
    setState(() {
      _spotlighting = true;
      _spotlightError = null;
    });
    try {
      await DiscoverSpotlightService.spotlightMe();
      if (mounted) setState(() => _isSpotlighted = true);
    } on InsufficientCoinsException catch (e) {
      if (mounted) showInsufficientCoinsSheet(context, e);
    } catch (e) {
      if (mounted) setState(() => _spotlightError = 'Could not spotlight: $e');
    } finally {
      if (mounted) setState(() => _spotlighting = false);
    }
  }

  Widget _spotlightSection() {
    if (_isSpotlighted) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: AppTheme.card(borderColor: AppColors.secondary.withOpacity(0.4)),
        child: const Row(
          children: [
            Icon(Icons.wb_incandescent_outlined, size: 16, color: AppColors.secondary),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                "You're spotlighted — showing near the top of Discover for the next 24 hours.",
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.4),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _spotlighting ? null : _spotlightMe,
          icon: _spotlighting
              ? const SizedBox(height: 14, width: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wb_incandescent_outlined, size: 16, color: AppColors.secondary),
          label: _spotlighting
              ? const Text('Spotlighting...')
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Get Discover Spotlight'),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.coin.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.monetization_on, size: 11, color: AppColors.coin),
                          const SizedBox(width: 2),
                          Text(
                            '${FeatureCoinCosts.spotlight}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.coin),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        if (_spotlightError != null) ...[
          const SizedBox(height: 6),
          Text(_spotlightError!, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
        ],
      ],
    );
  }

  Future<void> _toggleFollow() async {
    final myId = SupabaseService.currentUserId;
    final targetId = widget.userId;
    if (myId == null || targetId == null) return;
    if (!await GuestGate.allow(context, action: 'follow creators')) return;
    if (_isFollowing) {
      await ProfileService.unfollow(myId, targetId);
    } else {
      await ProfileService.follow(myId, targetId);
    }
    await _load();
  }

  Future<void> _shareProfile() async {
    final p = _profile;
    if (p == null) return;
    await Share.share(
      "Check out @${p.username} on Viyo — ${p.bio.isEmpty ? 'creator profile' : p.bio}",
    );
  }

  Future<void> _messageUser(UserProfile p) async {
    if (!await GuestGate.allow(context, action: 'message creators')) return;
    if (!mounted) return;

    // A dialog rather than a full loading screen — starting a
    // conversation is one request and should feel instant, not like a
    // navigation.
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final conversation = await MessagingService.startConversation(p.id);
      if (!mounted) return;
      Navigator.of(context).pop(); // close the loading dialog
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conversation.id,
            otherUserId: p.id,
            otherName: p.displayName.isNotEmpty ? p.displayName : p.username,
            otherAvatarUrl: p.avatarUrl,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorMessage(e))),
      );
    }
  }

  List<Post> get _visiblePosts {
    if (_tab == 1) return _posts.where((p) => p.postType == PostType.video).toList();
    if (_tab == 2) return _posts.where((p) => p.postType == PostType.photo).toList();
    return _posts;
  }

  Future<void> _openCreatorContent(Post selected) async {
    final index = _posts.indexWhere((p) => p.id == selected.id);
    if (index < 0) return;

    final media = _posts
        .where((p) => p.postType == PostType.photo || p.postType == PostType.video)
        .map((p) => ViyoPostMedia.fromPost(p))
        .toList();
    final mediaIndex = media.indexWhere((m) => m.id == selected.id);
    if (mediaIndex < 0) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ViyoPostViewer(
          posts: media,
          initialIndex: mediaIndex,
          onLike: () => _likePost(selected),
          onComment: () => _commentPost(selected),
          onShare: () => _sharePost(selected),
          onLikePost: (postId) => _likePostById(postId),
          onCommentPost: (postId) => _commentPostById(postId),
          onSharePost: (postId) => _sharePostById(postId),
        ),
      ),
    );
  }

  Future<void> _likePostById(String postId) async {
    final matches = _posts.where((p) => p.id == postId).toList();
    if (matches.isEmpty) return;
    final post = matches.first;
    await _likePost(post);
  }

  Future<void> _commentPostById(String postId) async {
    final matches = _posts.where((p) => p.id == postId).toList();
    if (matches.isEmpty) return;
    final post = matches.first;
    await _commentPost(post);
  }

  Future<void> _sharePostById(String postId) async {
    final matches = _posts.where((p) => p.id == postId).toList();
    if (matches.isEmpty) return;
    final post = matches.first;
    await _sharePost(post);
  }

  Future<void> _likePost(Post post) async {
    if (!await GuestGate.allow(context, action: 'like posts')) return;
    try {
      await PostService.toggleLike(post);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update like: ${friendlyErrorMessage(e)}')),
      );
    }
  }

  Future<void> _commentPost(Post post) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PostDetailScreen(post: post)),
    );
    if (mounted) await _load();
  }

  Future<void> _sharePost(Post post) async {
    await Share.share(
      post.mediaUrl ?? post.caption,
      subject: 'Viyo post by ${post.authorUsername ?? 'creator'}',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: _ProfileSkeleton(),
      );
    }

    if (_profile == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: AppColors.textSecondary, size: 32),
                const SizedBox(height: 12),
                Text(
                  _loadError ?? "Couldn't load this profile.",
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                OutlinedButton(onPressed: _load, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      );
    }

    final p = _profile!;
    final posts = _visiblePosts;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          '@${p.username}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (_isOwnProfile) ...[
            // The coin Store is hidden while it's reworked: it sold a "verified" check and achievement badges for
            // coins, and its purchase functions take the price from the app (see store_screen.dart).
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          ] else ...[
            IconButton(
              icon: const Icon(Icons.ios_share_outlined),
              onPressed: _shareProfile,
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) async {
                if (value == 'report') {
                  await showReportSheet(context, targetType: 'user', targetId: p.id);
                } else if (value == 'block' || value == 'unblock') {
                  await _toggleBlock();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'report',
                  child: Row(
                    children: [
                      Icon(Icons.flag_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Report user'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: _isBlocked ? 'unblock' : 'block',
                  child: Row(
                    children: [
                      const Icon(Icons.block, color: Colors.redAccent, size: 18),
                      const SizedBox(width: 8),
                      Text(_isBlocked ? 'Unblock user' : 'Block user'),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        color: AppColors.primary,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Hero(
                          tag: 'profile-avatar-${p.id}',
                          child: Container(
                            padding: EdgeInsets.all(p.isPremium ? 3 : 0),
                            decoration: p.isPremium
                                ? const BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(
                                      colors: [AppColors.primary, AppColors.secondary],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                  )
                                : null,
                            child: CircleAvatar(
                              radius: 46,
                              backgroundColor: AppColors.surfaceBorder,
                              backgroundImage: p.avatarUrl == null
                                  ? null
                                  : CachedNetworkImageProvider(p.avatarUrl!),
                              child: p.avatarUrl == null
                                  ? Text(
                                      p.displayName.isNotEmpty
                                          ? p.displayName[0].toUpperCase()
                                          : '?',
                                      style: const TextStyle(
                                        fontSize: 30,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _stat('${_posts.length}', 'Posts'),
                              _stat('$_totalViews', 'Views'),
                              _stat('$_followers', 'Followers'),
                              _stat('$_following', 'Following'),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              p.displayName,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          // Bought with coins, so it marks a supporter, not a verified identity.
                          if (p.isPremium) ...[
                            const SizedBox(width: 6),
                            const Tooltip(
                              message: 'Supporter',
                              child: Icon(Icons.favorite, color: AppColors.secondary, size: 16),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '@${p.username}',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (p.bio.trim().isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          p.bio,
                          style: const TextStyle(
                            color: Colors.white70,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _isOwnProfile
                              ? OutlinedButton(
                                  onPressed: () => Navigator.of(context)
                                      .push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          EditProfileScreen(profile: p),
                                    ),
                                  )
                                      .then((_) => _load()),
                                  child: const Text('Edit profile'),
                                )
                              : ElevatedButton(
                                  onPressed: _toggleFollow,
                                  style: _isFollowing
                                      ? ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.surface,
                                          foregroundColor: Colors.white,
                                        )
                                      : null,
                                  child: Text(
                                    _isFollowing ? 'Following' : 'Follow',
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        if (!_isOwnProfile) ...[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _messageUser(p),
                              child: const Text('Message'),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _shareProfile,
                            child: const Text('Share'),
                          ),
                        ),
                      ],
                    ),
                    if (!_isOwnProfile && kIsWeb && _donationsOpen) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            if (!await GuestGate.allow(context, action: 'donate')) return;
                            if (!context.mounted) return;
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => DonateScreen(
                                creatorId: p.id,
                                creatorName: p.displayName.isNotEmpty ? p.displayName : '@${p.username}',
                              ),
                            ));
                          },
                          icon: const Icon(Icons.volunteer_activism_rounded, size: 18),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.coin,
                            foregroundColor: AppColors.background,
                          ),
                          label: const Text('Donate'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: AppTheme.glowCard(
                        glowColor: AppColors.coin,
                        glowOpacity: 0.14,
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.local_fire_department_outlined, color: AppColors.coin),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Rank ${p.rank}  ·  Level ${p.level}  ·  ${p.currentStreak} day streak',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (_isOwnProfile)
                            GestureDetector(
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const WalletScreen()),
                              ),
                              child: CoinBadge(amount: p.pointsBalance),
                            ),
                        ],
                      ),
                    ),
                    if (_isOwnProfile) ...[
                      const SizedBox(height: 10),
                      _spotlightSection(),
                    ],
                    // Web only: one labelled ad on other creators' profiles, spaced away from the buttons.
                    if (!_isOwnProfile) const WebAdCard(placement: 'profile', margin: EdgeInsets.only(top: 18)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        _tabButton(0, Icons.grid_on_rounded, 'Posts'),
                        _tabButton(1, Icons.play_circle_outline, 'Videos'),
                        _tabButton(2, Icons.photo_outlined, 'Photos'),
                        if (_series.isNotEmpty) _tabButton(3, Icons.auto_awesome, 'Series'),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),
            if (_tab == 3)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) => _SeriesGridTile(
                      series: _series[i],
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => SeriesDetailScreen(series: _series[i])),
                      ),
                    ),
                    childCount: _series.length,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: gridColumnsFor(MediaQuery.sizeOf(context).width, phone: 2),
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 0.72,
                  ),
                ),
              )
            else if (posts.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: AppColors.textMuted.withOpacity(0.08),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.grid_on_outlined, color: AppColors.textMuted, size: 24),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _isOwnProfile ? 'No posts yet' : 'No posts here yet',
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) => _mediaTile(posts[i]),
                    childCount: posts.length,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: gridColumnsFor(MediaQuery.sizeOf(context).width, phone: 3),
                    crossAxisSpacing: 3,
                    mainAxisSpacing: 3,
                    childAspectRatio: 0.78,
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _tabButton(int index, IconData icon, String label) {
    final active = _tab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Icon(
                icon,
                size: 20,
                color: active ? AppColors.primary : AppColors.textMuted,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                  color: active ? Colors.white : AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: 2,
                width: active ? 32 : 0,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mediaTile(Post post) {
    final isVideo = post.postType == PostType.video;
    final isText = post.mediaUrl == null;

    return GestureDetector(
      onTap: () => isText ? _commentPost(post) : _openCreatorContent(post),
      onDoubleTap: () => _likePost(post),
      onLongPress: _isOwnProfile ? () => _showPostMenu(post) : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!isText && post.thumbnailUrl != null)
              RetryableNetworkImage(
                imageUrl: post.thumbnailUrl!,
                fit: BoxFit.cover,
                // Grid tile, so 400 is generous.
                memCacheWidth: 400,
                placeholder: (_, __) => Shimmer.fromColors(
                  baseColor: AppColors.surfaceBorder,
                  highlightColor: AppColors.surface,
                  child: Container(color: Colors.white),
                ),
              )
            else if (!isText)
              // No thumbnail — never fall back to loading post.mediaUrl
              // (the raw video file) through this image widget; see
              // post_card.dart's own identical fix for why.
              Container(
                color: AppColors.surfaceBorder,
                child: const Icon(
                  Icons.movie_outlined,
                  color: AppColors.textMuted,
                ),
              )
            else
              Container(
                color: AppColors.surface,
                padding: const EdgeInsets.all(10),
                child: Text(
                  post.caption,
                  maxLines: 7,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ),
            if (isVideo)
              Positioned(
                right: 7,
                bottom: 7,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(.65),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.play_arrow_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      if (post.durationSeconds != null)
                        Text(
                          _fmtDuration(post.durationSeconds!),
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (post.postType == PostType.photo)
              const Positioned(
                right: 7,
                bottom: 7,
                child: Icon(
                  Icons.photo_outlined,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            Positioned(
              top: 7,
              right: 7,
              child: Material(
                color: Colors.black45,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _sharePost(post),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.ios_share_outlined, size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
            if (post.isPinned)
              const Positioned(
                left: 7,
                top: 7,
                child: Icon(Icons.push_pin, size: 15, color: Colors.white),
              ),
            if (post.isBoosted)
              const Positioned(
                left: 7,
                bottom: 7,
                child: Icon(
                  Icons.trending_up,
                  size: 15,
                  color: AppColors.secondary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showTextPost(Post post) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
        child: Text(
          post.caption,
          style: const TextStyle(fontSize: 17, height: 1.45),
        ),
      ),
    );
  }

  String _fmtDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _showPostMenu(Post post) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                post.isPinned
                    ? Icons.push_pin
                    : Icons.push_pin_outlined,
              ),
              title: Text(
                post.isPinned ? 'Unpin from profile' : 'Pin to top of profile',
              ),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(
              leading: Icon(
                post.isArchived
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined,
              ),
              title: Text(
                post.isArchived ? 'Unarchive' : 'Archive',
              ),
              onTap: () => Navigator.pop(ctx, 'archive'),
            ),
            ListTile(
              leading: Icon(
                post.isPrivate ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              ),
              title: Text(
                post.isPrivate ? 'Make public' : 'Hide from public',
              ),
              onTap: () => Navigator.pop(ctx, 'private'),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Change thumbnail'),
              onTap: () => Navigator.pop(ctx, 'thumbnail'),
            ),
            if (post.isEpisode)
              ListTile(
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Free or paid'),
                subtitle: Text(
                  post.isFree == true
                      ? 'Currently: always free'
                      : post.isFree == false
                          ? 'Currently: always paid'
                          : 'Currently: default (by episode number)',
                  style: const TextStyle(fontSize: 11),
                ),
                onTap: () => Navigator.pop(ctx, 'free'),
              ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: AppColors.danger,
              ),
              title: const Text(
                'Delete post',
                style: TextStyle(color: AppColors.danger),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );

    if (action == null) return;
    try {
      if (action == 'pin') {
        await PostService.setPinned(post.id, !post.isPinned);
      } else if (action == 'archive') {
        await PostService.setArchived(post.id, !post.isArchived);
      } else if (action == 'private') {
        await PostService.setPrivate(post.id, !post.isPrivate);
      } else if (action == 'thumbnail') {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1080,
          imageQuality: 85,
        );
        if (picked == null) return;
        final userId = SupabaseService.currentUserId;
        if (userId == null) return;
        await PostService.updateThumbnail(post.id, picked, userId);
      } else if (action == 'free') {
        final choice = await _showFreeOverrideDialog(post);
        if (choice == _FreeOverrideChoice.unchanged) return;
        await PostService.setFreeOverride(
          post.id,
          choice == _FreeOverrideChoice.free
              ? true
              : choice == _FreeOverrideChoice.paid
                  ? false
                  : null,
        );
      } else if (action == 'delete') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete post?'),
            content: const Text("This can't be undone."),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await PostService.deletePost(post);
        }
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action failed: ${friendlyErrorMessage(e)}')),
      );
    }
  }

  /// Three real choices, not a toggle — see Post.isFree's own comment:
  /// always free, always paid, or no override (fall back to the
  /// position-based "first kFreeEpisodeCount episodes" default). The
  /// dialog is pre-selected on whichever one the episode is already
  /// set to, and returns [_FreeOverrideChoice.unchanged] (distinct
  /// from re-picking the current state) when dismissed without a
  /// choice, so the caller can skip the write entirely.
  Future<_FreeOverrideChoice> _showFreeOverrideDialog(Post post) async {
    final result = await showDialog<_FreeOverrideChoice>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Free or paid', style: TextStyle(fontSize: 15)),
        children: [
          RadioListTile<_FreeOverrideChoice>(
            value: _FreeOverrideChoice.deflt,
            groupValue: post.isFree == null
                ? _FreeOverrideChoice.deflt
                : (post.isFree! ? _FreeOverrideChoice.free : _FreeOverrideChoice.paid),
            title: const Text('Default (by episode number)', style: TextStyle(fontSize: 13)),
            onChanged: (v) => Navigator.pop(ctx, v),
          ),
          RadioListTile<_FreeOverrideChoice>(
            value: _FreeOverrideChoice.free,
            groupValue: post.isFree == null
                ? _FreeOverrideChoice.deflt
                : (post.isFree! ? _FreeOverrideChoice.free : _FreeOverrideChoice.paid),
            title: const Text('Always free', style: TextStyle(fontSize: 13)),
            onChanged: (v) => Navigator.pop(ctx, v),
          ),
          RadioListTile<_FreeOverrideChoice>(
            value: _FreeOverrideChoice.paid,
            groupValue: post.isFree == null
                ? _FreeOverrideChoice.deflt
                : (post.isFree! ? _FreeOverrideChoice.free : _FreeOverrideChoice.paid),
            title: const Text('Always paid', style: TextStyle(fontSize: 13)),
            onChanged: (v) => Navigator.pop(ctx, v),
          ),
        ],
      ),
    );
    return result ?? _FreeOverrideChoice.unchanged;
  }
}

enum _FreeOverrideChoice { free, paid, deflt, unchanged }

/// Shown while a profile's data is loading — mimics the header layout
/// (avatar, stats, bio, rank card, grid) instead of a bare spinner.
class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surface,
      highlightColor: AppColors.surfaceBorder,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 24, 18, 0),
        physics: const NeverScrollableScrollPhysics(),
        children: [
          Row(
            children: [
              const CircleAvatar(radius: 46, backgroundColor: Colors.white),
              const SizedBox(width: 18),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: List.generate(
                    3,
                    (_) => Column(
                      children: [
                        Container(height: 16, width: 28, color: Colors.white),
                        const SizedBox(height: 6),
                        Container(height: 10, width: 42, color: Colors.white),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(height: 18, width: 160, color: Colors.white),
          const SizedBox(height: 10),
          Container(height: 12, width: 100, color: Colors.white),
          const SizedBox(height: 18),
          Container(
            height: 40,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          ),
          const SizedBox(height: 18),
          Container(
            height: 46,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          ),
          const SizedBox(height: 20),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 3,
            mainAxisSpacing: 3,
            childAspectRatio: 0.78,
            children: List.generate(9, (_) => Container(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

/// One series in a creator's profile grid — cover, title, episode
/// count. The Series tab only ever appears once a creator has at least
/// one series (see the tab row above), so there's no empty state here.
class _SeriesGridTile extends StatelessWidget {
  final Series series;
  final VoidCallback onTap;
  const _SeriesGridTile({required this.series, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.secondary.withOpacity(0.3)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              series.coverImageUrl != null
                  ? RetryableNetworkImage(
                      imageUrl: series.coverImageUrl!,
                      fit: BoxFit.cover,
                      memCacheWidth: 480,
                      errorWidget: (_, __, ___) => Container(
                        color: AppColors.surfaceBorder,
                        child: const Icon(Icons.auto_awesome, color: AppColors.secondary, size: 28),
                      ),
                    )
                  : Container(
                      color: AppColors.surfaceBorder,
                      child: const Icon(Icons.auto_awesome, color: AppColors.secondary, size: 28),
                    ),
              Positioned(
                left: 0, right: 0, bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 24, 8, 8),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        series.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${series.episodeCount} episode${series.episodeCount == 1 ? '' : 's'}',
                        style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
