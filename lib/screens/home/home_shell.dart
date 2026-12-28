
import 'package:flutter/material.dart';
import '../studio/studio_home_screen.dart';
import '../../services/pending_purchase.dart';
import '../../services/post_service.dart';
import '../../services/share_links.dart';
import '../../widgets/create_menu_sheet.dart';
import '../../widgets/viyo_glass_bottom_nav.dart';
import '../../widgets/viyo_side_nav.dart';
import '../../widgets/wide_layout.dart';
import '../creator/brand_campaigns_screen.dart';
import '../dramas/drama_home_screen.dart';
import '../mission_screen.dart';
import '../post/ai_repurpose_screen.dart';
import '../post/create_post_screen.dart';
import '../post/post_detail_screen.dart';
import '../post/upload_ai_drama_screen.dart';
import '../profile/profile_screen.dart';
import '../search_screen.dart';
import '../feed_screen.dart';
import '../video_feed_screen.dart';
import '../wallet/buy_coins_screen.dart';
import '../wallet/donate_screen.dart';
import '../wallet/subscribe_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openSharedPost();
      _resumePendingPurchase();
    });
  }

  /// Back from NardoPay's payment page (viyo.site/app is its return address): reopen the screen the purchase was
  /// started from, which keeps checking the server until NardoPay's payment is confirmed. Nothing is granted here.
  Future<void> _resumePendingPurchase() async {
    final pending = await PendingPurchase.peek();
    if (pending == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => switch (pending.kind) {
        'premium' => const SubscribeScreen(),
        'donation' => DonateScreen(creatorId: '', creatorName: 'the creator', resumeDonationId: pending.id),
        'campaign' => CampaignDetailScreen(campaignId: pending.id, waitForPayment: true),
        _ => const BuyCoinsScreen(),
      },
    ));
  }

  /// Opened from a shared link (www.viyo.site/p/<id> -> /app/?post=<id>):
  /// show that post on top of the feed.
  Future<void> _openSharedPost() async {
    final id = ShareLinks.takeOpenedPostId();
    if (id == null) return;
    try {
      final found = await PostService.getPostsByIds([id]);
      if (!mounted || found.isEmpty) return;
      final post = found.first;
      if (post.isPrivate) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => post.seriesId != null
            ? VideoFeedScreen(initialPostId: post.id, seriesId: post.seriesId)
            : PostDetailScreen(post: post),
      ));
    } catch (_) {
      // A link to a deleted post just lands on the feed.
    }
  }

  // Every one of these five screens fires its own network calls
  // (posts, series, profile data...) the moment it's built — an
  // IndexedStack with all five as children builds every single one
  // immediately at app start, regardless of which tab is actually
  // showing, which is what was turning app startup into a dozen-plus
  // parallel requests before the viewer had looked at four of the five
  // tabs. _visited tracks which tabs have actually been opened at
  // least once; build() below only instantiates a tab's real screen
  // once it's in this set, so the other four stay un-built (and fetch
  // nothing) until actually tapped. Once built, a screen stays in the
  // tree and keeps its state when switching away — same as a plain
  // IndexedStack — since _screens[i] is always the same widget
  // instance, just conditionally included.
  final Set<int> _visited = {0};

  // Missions dropped out of the tab bar (see ViyoGlassBottomNav) — the
  // "Create / Join Challenge" menu option below now pushes it as its
  // own screen instead of switching to a tab that no longer exists,
  // the same way "AI Short Drama" already worked.
  final _screens = const [
    FeedScreen(),
    SearchScreen(),
    CreatePostScreen(),
    ProfileScreen(),
    DramaHomeScreen(),
  ];

  // The "+" tab (index 2) is CreatePostScreen in the IndexedStack above
  // for the plain-upload choice, but never lands there directly — every
  // tap opens the create menu first, since "AI Short Drama" needs its
  // own pushed screen (a series + episode picker), not a fourth tab.
  Future<void> _handleNavTap(int index) async {
    if (index != 2) {
      setState(() { _index = index; _visited.add(index); });
      return;
    }

    final choice = await showCreateMenuSheet(context);
    if (!mounted || choice == null) return;

    switch (choice) {
      case CreateMenuChoice.studio:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const StudioHomeScreen()),
        );
        break;
      case CreateMenuChoice.aiClips:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AiRepurposeScreen()),
        );
        break;
      case CreateMenuChoice.photoVideo:
        setState(() { _index = 2; _visited.add(2); });
        break;
      case CreateMenuChoice.aiDrama:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const UploadAiDramaScreen()),
        );
        break;
      case CreateMenuChoice.challenge:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const MissionsScreen()),
        );
        break;
    }
  }

  // Widest each tab gets on a desktop screen, in tab order.
  static const _tabWidths = [640.0, 1100.0, 640.0, 960.0, 1200.0];

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopWeb(context);
    return Scaffold(
      extendBody: true,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop) ViyoSideNav(currentIndex: _index, onTap: _handleNavTap),
          Expanded(
            key: const ValueKey('tabs'),
            child: IndexedStack(
              index: _index,
              children: [
                for (var i = 0; i < _screens.length; i++)
                  _visited.contains(i)
                      ? WideFrame(
                          maxWidth: desktop ? _tabWidths[i] : double.infinity,
                          child: _screens[i],
                        )
                      : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar:
          desktop ? null : ViyoGlassBottomNav(currentIndex: _index, onTap: _handleNavTap),
    );
  }
}
