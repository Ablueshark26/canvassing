import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'map_widgets.dart';
import 'mapbox_service.dart';
import 'models.dart';

/// Map layer that draws the walking path along streets between stops.
/// Until the path loads (or if it can't), it draws straight lines instead.
class WalkingRouteLayer extends StatelessWidget {
  final List<LatLng> stops;
  final Color color;

  const WalkingRouteLayer({super.key, required this.stops, required this.color});

  @override
  Widget build(BuildContext context) {
    if (stops.length < 2) return const SizedBox.shrink();
    return FutureBuilder<WalkingRoute?>(
      future: MapboxService.walkingRoute(stops),
      builder: (context, snap) {
        final points = snap.data?.points ?? stops;
        return PolylineLayer(
          polylines: [
            Polyline(points: points, strokeWidth: 4, color: color.withAlpha(160)),
          ],
        );
      },
    );
  }
}

/// Small pill showing total walking distance and time for a route.
/// Place it inside a Stack on top of the map. Shows nothing when
/// directions aren't available.
class WalkingSummaryChip extends StatelessWidget {
  final List<LatLng> stops;
  const WalkingSummaryChip({super.key, required this.stops});

  @override
  Widget build(BuildContext context) {
    if (stops.length < 2 || !useMapbox) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return FutureBuilder<WalkingRoute?>(
      future: MapboxService.walkingRoute(stops),
      builder: (context, snap) {
        final walk = snap.data;
        if (walk == null) return const SizedBox.shrink();
        return IgnorePointer(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Material(
                elevation: 2,
                color: scheme.surface.withAlpha(235),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.directions_walk, size: 16, color: scheme.primary),
                      const SizedBox(width: 6),
                      Text(
                        '${formatDistance(walk.distanceMeters)} · '
                        '${formatDuration(walk.durationSeconds)}',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A stop's street address, looked up from its coordinates. Falls back to
/// the coordinates if no address can be found.
class AddressText extends StatelessWidget {
  final LatLng point;
  final TextStyle? style;
  final int maxLines;

  const AddressText({
    super.key,
    required this.point,
    this.style,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: MapboxService.addressFor(point),
      builder: (context, snap) {
        final String text;
        if (snap.connectionState != ConnectionState.done) {
          text = 'Finding address…';
        } else {
          text = snap.data ??
              '${point.latitude.toStringAsFixed(5)}, '
                  '${point.longitude.toStringAsFixed(5)}';
        }
        return Text(
          text,
          style: style,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }
}

/// Subtitle for a route card: stop count, walking distance and time, and
/// where the route starts.
class RouteCardSubtitle extends StatelessWidget {
  final CanvassRoute route;
  const RouteCardSubtitle({super.key, required this.route});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = route.stops.length;
    final countText = '$count ${count == 1 ? 'stop' : 'stops'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<WalkingRoute?>(
          future: MapboxService.walkingRoute(route.stops),
          builder: (context, snap) {
            final walk = snap.data;
            return Text(
              walk == null
                  ? countText
                  : '$countText · ${formatDistance(walk.distanceMeters)} · '
                      '${formatDuration(walk.durationSeconds)} walk',
            );
          },
        ),
        if (route.stops.isNotEmpty)
          FutureBuilder<String?>(
            future: MapboxService.addressFor(route.stops.first),
            builder: (context, snap) {
              final address = snap.data;
              if (address == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Icon(Icons.place_outlined, size: 14, color: scheme.outline),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Starts at $address',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
