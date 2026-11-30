import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'canvasser_route_screen.dart';
import 'firestore_service.dart';
import 'map_widgets.dart';
import 'models.dart';
import 'walking_widgets.dart';
import 'widgets.dart';

/// Each route gets its own color so routes are easy to tell apart on the map.
const List<Color> _routeColors = [
  Color(0xFF3F51B5), // indigo
  Color(0xFFE53935), // red
  Color(0xFF00897B), // teal
  Color(0xFFF57C00), // orange
  Color(0xFF8E24AA), // purple
  Color(0xFF43A047), // green
];

Color _routeColor(int index) => _routeColors[index % _routeColors.length];

/// Canvasser home: a map of every assigned route, with the route list in a
/// draggable sheet. Tap a route (in the list or on the map) to focus it,
/// then open it to start canvassing.
class CanvasserHome extends StatefulWidget {
  final AppUser user;
  const CanvasserHome({super.key, required this.user});

  @override
  State<CanvasserHome> createState() => _CanvasserHomeState();
}

class _CanvasserHomeState extends State<CanvasserHome> {
  late final Stream<List<CanvassRoute>> _stream = Db.canvasserRoutes();
  final MapController _mapController = MapController();
  String? _selectedId;

  static const _fitPadding = EdgeInsets.fromLTRB(48, 64, 48, 280);

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _fit(List<LatLng> points) {
    if (points.isEmpty) return;
    if (points.length == 1) {
      _mapController.move(points.first, 16);
      return;
    }
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: points,
        padding: _fitPadding,
        maxZoom: 17,
      ),
    );
  }

  void _select(CanvassRoute route) {
    setState(() => _selectedId = route.id);
    _fit(route.stops);
  }

  void _showAll(List<CanvassRoute> routes) {
    setState(() => _selectedId = null);
    _fit([for (final r in routes) ...r.stops]);
  }

  void _open(CanvassRoute route) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CanvasserRouteScreen(routeId: route.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My routes'),
        actions: [
          UserMenuButton(user: widget.user),
          const SizedBox(width: 8),
        ],
      ),
      body: StreamBuilder<List<CanvassRoute>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return MessageView(
              icon: Icons.error_outline,
              title: 'Could not load your routes',
              message: '${snap.error}',
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final routes = snap.data!;
          if (routes.isEmpty) {
            return const MessageView(
              icon: Icons.assignment_late_outlined,
              title: 'No routes assigned yet',
              message:
                  'Ask an organizer to assign you a route. It will show up here automatically.',
            );
          }
          return _buildContent(routes);
        },
      ),
    );
  }

  Widget _buildContent(List<CanvassRoute> routes) {
    // If the selected route was unassigned or deleted, fall back to "all".
    CanvassRoute? selected;
    for (final r in routes) {
      if (r.id == _selectedId) selected = r;
    }

    final allStops = [for (final r in routes) ...r.stops];

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: routeMapOptions(allStops),
          children: [
            buildTileLayer(),
            // Unselected routes: faint straight lines. The selected route
            // gets the real walking path.
            PolylineLayer(
              polylines: [
                for (var i = 0; i < routes.length; i++)
                  if (routes[i].id != selected?.id && routes[i].stops.length > 1)
                    Polyline(
                      points: routes[i].stops,
                      strokeWidth: 4,
                      color: _routeColor(i).withAlpha(selected == null ? 200 : 80),
                    ),
              ],
            ),
            if (selected != null)
              WalkingRouteLayer(
                stops: selected.stops,
                color: _routeColor(routes.indexOf(selected)),
              ),
            MarkerLayer(markers: _markers(routes, selected)),
          ],
        ),
        const MapCredit(),
        if (selected != null) WalkingSummaryChip(stops: selected.stops),
        _RoutesSheet(
          routes: routes,
          selected: selected,
          onSelect: _select,
          onOpen: _open,
          onShowAll: () => _showAll(routes),
        ),
      ],
    );
  }

  List<Marker> _markers(List<CanvassRoute> routes, CanvassRoute? selected) {
    final markers = <Marker>[];
    for (var i = 0; i < routes.length; i++) {
      final route = routes[i];
      if (route.stops.isEmpty) continue;
      final color = _routeColor(i);

      if (route.id == selected?.id) {
        // Focused route: every stop, numbered.
        for (var s = 0; s < route.stops.length; s++) {
          markers.add(
            Marker(
              point: route.stops[s],
              width: 38,
              height: 38,
              child: NumberedPin(number: s + 1, color: color, size: 38),
            ),
          );
        }
      } else {
        // Other routes: one pin at the start, numbered by route.
        markers.add(
          Marker(
            point: route.stops.first,
            width: 40,
            height: 40,
            child: GestureDetector(
              onTap: () => _select(route),
              child: Opacity(
                opacity: selected == null ? 1 : 0.55,
                child: NumberedPin(number: i + 1, color: color),
              ),
            ),
          ),
        );
      }
    }
    return markers;
  }
}

/// Draggable list of routes shown over the map.
class _RoutesSheet extends StatelessWidget {
  final List<CanvassRoute> routes;
  final CanvassRoute? selected;
  final void Function(CanvassRoute) onSelect;
  final void Function(CanvassRoute) onOpen;
  final VoidCallback onShowAll;

  const _RoutesSheet({
    required this.routes,
    required this.selected,
    required this.onSelect,
    required this.onOpen,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.38,
      minChildSize: 0.14,
      maxChildSize: 0.9,
      builder: (context, controller) => Material(
        elevation: 8,
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          controller: controller,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${routes.length} ${routes.length == 1 ? 'route' : 'routes'} assigned to you',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (selected != null && routes.length > 1)
                    TextButton(
                      onPressed: onShowAll,
                      child: const Text('Show all'),
                    ),
                ],
              ),
            ),
            for (var i = 0; i < routes.length; i++)
              _RouteCard(
                route: routes[i],
                number: i + 1,
                color: _routeColor(i),
                isSelected: routes[i].id == selected?.id,
                onSelect: () => onSelect(routes[i]),
                onOpen: () => onOpen(routes[i]),
              ),
          ],
        ),
      ),
    );
  }
}

class _RouteCard extends StatelessWidget {
  final CanvassRoute route;
  final int number;
  final Color color;
  final bool isSelected;
  final VoidCallback onSelect;
  final VoidCallback onOpen;

  const _RouteCard({
    required this.route,
    required this.number,
    required this.color,
    required this.isSelected,
    required this.onSelect,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      color: isSelected ? scheme.primaryContainer.withAlpha(110) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected ? color : scheme.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          ListTile(
            leading: NumberedPin(number: number, color: color, size: 36),
            title: Text(route.name),
            subtitle: RouteCardSubtitle(route: route),
            isThreeLine: true,
            onTap: onSelect,
          ),
          if (isSelected)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: FilledButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.directions_walk),
                label: const Text('Open route'),
              ),
            ),
        ],
      ),
    );
  }
}
