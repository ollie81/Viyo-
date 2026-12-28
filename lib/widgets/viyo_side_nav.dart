import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Desktop replacement for the bottom bar. Uses the same tab indexes.
class ViyoSideNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const ViyoSideNav({super.key, required this.currentIndex, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return NavigationRail(
      backgroundColor: AppColors.surface,
      selectedIndex: currentIndex,
      onDestinationSelected: onTap,
      labelType: NavigationRailLabelType.all,
      minWidth: 88,
      leading: const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('Viyo',
            style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800, fontSize: 22)),
      ),
      destinations: const [
        NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: Text('Home')),
        NavigationRailDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore_rounded), label: Text('Discover')),
        NavigationRailDestination(icon: Icon(Icons.add_circle, color: AppColors.primary), label: Text('Post')),
        NavigationRailDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: Text('Profile')),
        NavigationRailDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome_rounded), label: Text('Dramas')),
      ],
    );
  }
}
