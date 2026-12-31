import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/screens/activity_screen.dart';
import 'package:qbit_web/screens/browse_screen.dart';
import 'package:qbit_web/screens/connect_screen.dart';
import 'package:qbit_web/screens/favorites_screen.dart';
import 'package:qbit_web/screens/nas_screen.dart';
import 'package:qbit_web/screens/plex_screen.dart';
import 'package:qbit_web/screens/search_screen.dart';
import 'package:qbit_web/screens/settings_screen.dart';
import 'package:qbit_web/screens/torrents_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/feedback.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/sheets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  unawaited(state.init());
  runApp(AppScope(state: state, child: const QbitApp()));
}

/// Pushed pages fade in while rising a little: quick, and the same on every
/// platform. Instant when the system asks for reduced motion.
class _FadeUpTransitions extends PageTransitionsBuilder {
  const _FadeUpTransitions();

  static final CurveTween _ease = CurveTween(curve: Curves.easeOutCubic);
  static final Animatable<Offset> _rise = Tween(
    begin: const Offset(0, 0.02),
    end: Offset.zero,
  ).chain(_ease);

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return FadeTransition(
      opacity: animation.drive(_ease),
      child: SlideTransition(
        position: animation.drive(_rise),
        child: child,
      ),
    );
  }
}

ThemeData _withTransitions(ThemeData theme) => theme.copyWith(
  pageTransitionsTheme: PageTransitionsTheme(
    builders: {
      for (final platform in TargetPlatform.values)
        platform: const _FadeUpTransitions(),
    },
  ),
);

class QbitApp extends StatelessWidget {
  const QbitApp({super.key});

  static final ThemeData _light = _withTransitions(AppTheme.light);
  static final ThemeData _dark = _withTransitions(AppTheme.dark);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Torrent butler',
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      home: const _Root(),
    );
  }
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  bool _wasConnected = false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_wasConnected && !state.connected) {
      // a torrent or dialog left open would sit on top of the login form
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      });
    }
    _wasConnected = state.connected;
    if (!state.ready) return const _Splash();
    if (!state.connected) {
      return const PageTitle(title: 'Log in', child: ConnectScreen());
    }
    return const Shell();
  }
}

/// Continues the HTML splash of web/index.html until the first API answer, so
/// start-up is one steady picture. Keep the two in step.
class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image(
            image: AssetImage('assets/logo.png'),
            width: 80,
            height: 80,
            excludeFromSemantics: true,
          ),
          SizedBox(height: Space.xl),
          SizedBox(
            width: 120,
            child: LinearProgressIndicator(
              minHeight: 4,
              semanticsLabel: 'Loading',
            ),
          ),
        ],
      ),
    ),
  );
}

class _Destination {
  const _Destination(
    this.label,
    this.page,
    this.icon,
    this.selectedIcon,
    this.screen, {
    this.primary = false,
  });
  final String label;

  /// Permission key (see AppState.can), unique per destination.
  final String page;
  final IconData icon;
  final IconData selectedIcon;
  final Widget screen;

  /// First in line for one of the four slots next to "More" where there is no
  /// room for every page.
  final bool primary;
}

/// Every page, in rail order. The first one a login may open is its home.
const _destinations = <_Destination>[
  _Destination(
    'Browse',
    'browse',
    Icons.explore_outlined,
    Icons.explore,
    BrowseScreen(),
    primary: true,
  ),
  _Destination(
    'Search',
    'search',
    Icons.search,
    Icons.search,
    SearchScreen(),
  ),
  _Destination(
    'Library',
    'library',
    Icons.download_outlined,
    Icons.download,
    TorrentsScreen(),
    primary: true,
  ),
  _Destination(
    'Favorites',
    'favorites',
    Icons.star_border,
    Icons.star,
    FavoritesScreen(),
    primary: true,
  ),
  _Destination(
    'Activity',
    'activity',
    Icons.notifications_none,
    Icons.notifications,
    ActivityScreen(),
    primary: true,
  ),
  _Destination(
    'Plex',
    'plex',
    Icons.movie_filter_outlined,
    Icons.movie_filter,
    PlexScreen(),
  ),
  _Destination(
    'NAS',
    'nas',
    Icons.storage_outlined,
    Icons.storage,
    NasScreen(),
  ),
  _Destination(
    'Settings',
    'settings',
    Icons.settings_outlined,
    Icons.settings,
    SettingsScreen(),
  ),
];

/// How the pages are offered, from the window's width AND height.
enum _NavStyle {
  /// Four pages and "More" at the bottom: phones.
  bar,

  /// The same five slots at the side: landscape phones, where a full rail
  /// would not fit in height and a bottom bar would eat the page.
  shortRail,

  /// Every page, label below icon: tablets and small windows.
  rail,

  /// Every page, label beside icon: desktops.
  wideRail;

  factory _NavStyle.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.width < Breakpoints.compact) return bar;
    if (size.height < 560) return shortRail;
    if (size.width < Breakpoints.expanded) return rail;
    return wideRail;
  }

  bool get hasMore => this == bar || this == shortRail;
}

/// Adaptive shell around the pages. A page is built on its first visit (so it
/// asks the server for nothing before that) and then kept, with its scroll
/// position and results. Pages that are not showing have [TickerMode] off,
/// which is their cue to stop polling.
///
/// Details (a torrent, a release group) open in a navigator of their own, so
/// the rail stays next to them; on phones they cover the bottom bar.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String _page = _destinations.first.page;
  final Set<String> _visited = {};

  /// Pages to return to with the browser's Back button, oldest first.
  final List<String> _trail = [];

  /// Hold on to the pages and what is open above them while the navigation
  /// around them changes form (a rotated phone, a resized window).
  final GlobalKey<NavigatorState> _navigator = GlobalKey();
  final GlobalKey _pagesKey = GlobalKey();

  /// Whether something is open above the pages.
  bool _covered = false;

  void _closeDetails() =>
      _navigator.currentState?.popUntil((route) => route.isFirst);

  /// Whether a page with unsaved changes lets go of them.
  Future<bool> _mayLeave() async =>
      await AppScope.read(context).leaveGuard?.call() ?? true;

  Future<void> _open(_Destination d) async {
    if (AppScope.read(context).leaveGuard != null) {
      if (!await _mayLeave() || !mounted) return;
    }
    _closeDetails();
    if (d.page == _page) return;
    setState(() {
      _trail
        ..remove(d.page)
        ..add(_page);
      _page = d.page;
    });
  }

  void _goTo(String label) {
    final state = AppScope.read(context);
    for (final d in _destinations) {
      if (d.label == label && state.can(d.page)) {
        unawaited(_open(d));
        return;
      }
    }
  }

  void _back() {
    if (_covered) {
      _navigator.currentState?.maybePop();
    } else if (_trail.isNotEmpty) {
      setState(() => _page = _trail.removeLast());
    }
  }

  bool _onNavigation(NavigationNotification notification) {
    if (notification.canHandlePop != _covered) {
      setState(() => _covered = notification.canHandlePop);
    }
    return false;
  }

  Future<void> _more(List<_Destination> pages, _Destination current) async {
    final state = AppScope.read(context);
    final leave = state.authRequired ? 'Log out' : 'Change server';
    final choice = await showPicker<Object>(
      context,
      title: 'More',
      children: (ctx, _) => [
        for (final d in pages)
          ListTile(
            leading: Icon(d == current ? d.selectedIcon : d.icon),
            title: Text(d.label),
            selected: d == current,
            onTap: () => Navigator.pop(ctx, d),
          ),
        if (pages.isNotEmpty) const Divider(height: Space.lg),
        ListTile(
          leading: const Icon(Icons.logout),
          title: Text(leave),
          subtitle: state.authRequired
              ? Text('Logged in as ${state.role}')
              : null,
          onTap: () => Navigator.pop(ctx, leave),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice is _Destination) {
      await _open(choice);
    } else {
      await _logout();
    }
  }

  Future<void> _logout() async {
    final state = AppScope.read(context);
    if (await _mayLeave()) await state.logout();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // user logins only get the pages the admin enabled
    final allowed = [
      for (final d in _destinations)
        if (state.can(d.page)) d,
    ];
    if (allowed.isEmpty) return _NoPages(onLeave: state.logout);

    // a page this login may not open (or that just got disabled) falls back
    // to the first allowed one
    final current = allowed.firstWhere(
      (d) => d.page == _page,
      orElse: () => allowed.first,
    );
    if (_page != current.page && _covered) {
      // what is open belongs to the page that just went away
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).popUntil((route) => route.isFirst); // dialogs
        _closeDetails();
      });
    }
    _page = current.page;
    _visited
      ..add(_page)
      ..removeWhere((page) => !allowed.any((d) => d.page == page));
    _trail.removeWhere((page) => !_visited.contains(page));

    final pages = _TabFade(
      key: _pagesKey,
      page: _page,
      child: IndexedStack(
        index: _destinations.indexOf(current),
        sizing: StackFit.expand,
        children: [
          for (final d in _destinations)
            if (_visited.contains(d.page))
              TickerMode(
                key: ValueKey(d.page),
                enabled: d == current,
                child: PageTitle(title: d.label, child: d.screen),
              )
            else
              SizedBox.shrink(key: ValueKey(d.page)),
        ],
      ),
    );

    final style = _NavStyle.of(context);
    final bar = style == _NavStyle.bar;
    final content = NotificationListener<NavigationNotification>(
      onNotification: _onNavigation,
      child: Navigator(
        key: _navigator,
        onDidRemovePage: (_) {},
        pages: [
          MaterialPage<void>(
            child: bar
                ? Scaffold(
                    body: pages,
                    bottomNavigationBar: _bar(allowed, current),
                  )
                : pages,
          ),
        ],
      ),
    );
    return ShellNav(
      goTo: _goTo,
      child: PopScope(
        canPop: _trail.isEmpty && !_covered,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: bar
            ? content
            : Scaffold(
                body: Row(
                  children: [
                    // Tab goes through the whole rail, then the whole page
                    FocusTraversalGroup(child: _rail(style, allowed, current)),
                    const VerticalDivider(width: 1),
                    Expanded(
                      // a node of its own: a route blocks the semantics of
                      // what was painted before it, here the rail
                      child: Semantics(
                        container: true,
                        child: FocusTraversalGroup(child: content),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  /// The pages with a slot of their own and those behind "More".
  (List<_Destination>, List<_Destination>) _split(List<_Destination> allowed) {
    const slots = 4;
    if (allowed.length <= slots) return (allowed, const []);
    final chosen = [
      ...allowed.where((d) => d.primary),
      ...allowed.where((d) => !d.primary),
    ].take(slots).toSet();
    return (
      [...allowed.where(chosen.contains)],
      [...allowed.where((d) => !chosen.contains(d))],
    );
  }

  Widget _icon(_Destination d, {required bool active}) {
    final icon = Icon(active ? d.selectedIcon : d.icon);
    final unread = AppScope.of(context).status?.unreadEvents ?? 0;
    return d.page == 'activity' && unread > 0
        ? Badge.count(count: unread, child: icon)
        : icon;
  }

  Widget _bar(List<_Destination> allowed, _Destination current) {
    final (slots, more) = _split(allowed);
    final index = slots.indexOf(current);
    return NavigationBar(
      selectedIndex: index < 0 ? slots.length : index,
      onDestinationSelected: (i) =>
          i < slots.length ? _open(slots[i]) : _more(more, current),
      destinations: [
        for (final d in slots)
          NavigationDestination(
            icon: _icon(d, active: false),
            selectedIcon: _icon(d, active: true),
            label: d.label,
          ),
        const NavigationDestination(
          icon: Icon(Icons.menu),
          label: 'More',
        ),
      ],
    );
  }

  Widget _rail(
    _NavStyle style,
    List<_Destination> allowed,
    _Destination current,
  ) {
    final state = AppScope.read(context);
    final wide = style == _NavStyle.wideRail;
    final (slots, more) = style.hasMore
        ? _split(allowed)
        : (allowed, const <_Destination>[]);
    final index = slots.indexOf(current);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final leave = state.authRequired ? 'Log out' : 'Change server';

    NavigationRailDestination destination(
      Widget icon,
      Widget selected,
      String label,
    ) => NavigationRailDestination(
      icon: style.hasMore ? Tooltip(message: label, child: icon) : icon,
      selectedIcon: style.hasMore
          ? Tooltip(message: label, child: selected)
          : selected,
      label: Text(label),
    );

    final rail = NavigationRail(
      // scrolls whatever the height and text size
      scrollable: true,
      extended: wide,
      minWidth: 80,
      minExtendedWidth: 208,
      // beside the icon there is room for the regular text size
      selectedLabelTextStyle: wide
          ? text.labelLarge?.copyWith(color: scheme.onSurface)
          : null,
      unselectedLabelTextStyle: wide
          ? text.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            )
          : null,
      labelType: wide
          ? null
          : style.hasMore
          ? NavigationRailLabelType.none
          : NavigationRailLabelType.all,
      selectedIndex: index < 0 ? slots.length : index,
      onDestinationSelected: (i) =>
          i < slots.length ? _open(slots[i]) : _more(more, current),
      destinations: [
        for (final d in slots)
          destination(
            _icon(d, active: false),
            _icon(d, active: true),
            d.label,
          ),
        if (style.hasMore)
          destination(const Icon(Icons.menu), const Icon(Icons.menu), 'More'),
      ],
    );
    if (style.hasMore) return rail;

    const logo = Image(
      image: AssetImage('assets/logo.png'),
      width: 36,
      height: 36,
      excludeFromSemantics: true,
    );
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.xl,
                Space.lg,
                Space.lg,
                Space.sm,
              ),
              child: Row(
                children: [
                  logo,
                  if (wide) ...[
                    const SizedBox(width: Space.md),
                    Flexible(
                      child: Text(
                        'Torrent butler',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: rail),
            Padding(
              padding: const EdgeInsets.all(Space.md),
              child: wide
                  ? TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                        alignment: Alignment.centerLeft,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      icon: const Icon(Icons.logout, size: 20),
                      label: Text(leave),
                      onPressed: _logout,
                    )
                  : IconButton(
                      tooltip: leave,
                      icon: const Icon(Icons.logout, size: 20),
                      onPressed: _logout,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Short fade when another tab comes up: [child] shows the new page at once,
/// so only the incoming half of a "fade through" is needed.
class _TabFade extends StatefulWidget {
  const _TabFade({required this.page, required this.child, super.key});
  final String page;
  final Widget child;

  @override
  State<_TabFade> createState() => _TabFadeState();
}

class _TabFadeState extends State<_TabFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  late final Animation<double> _opacity = _controller.drive(
    Tween<double>(
      begin: 0.2,
      end: 1,
    ).chain(CurveTween(curve: Curves.easeOut)),
  );

  @override
  void didUpdateWidget(_TabFade old) {
    super.didUpdateWidget(old);
    if (old.page == widget.page) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}

/// A user login for which the admin has switched everything off.
class _NoPages extends StatelessWidget {
  const _NoPages({required this.onLeave});
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) => PageTitle(
    title: 'No access',
    child: Scaffold(
      body: SafeArea(
        child: EmptyState(
          icon: Icons.lock_outline,
          title: 'No pages are enabled for this login',
          message:
              'Ask the admin to enable some in Settings, under User access.',
          actionLabel: 'Log out',
          onAction: onLeave,
        ),
      ),
    ),
  );
}

/// Lets a screen switch the shell to another page by its label.
class ShellNav extends InheritedWidget {
  const ShellNav({required this.goTo, required super.child, super.key});
  final ValueChanged<String> goTo;

  static ShellNav? maybeOf(BuildContext c) =>
      c.getElementForInheritedWidgetOfExactType<ShellNav>()?.widget
          as ShellNav?;

  @override
  bool updateShouldNotify(ShellNav oldWidget) => false;
}
