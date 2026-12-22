import 'package:flutter/material.dart';

import 'campus_map_data.dart';
import 'campus_map_widgets.dart';

part 'mobile/campus_street_view_page.dart';
part 'windows/campus_street_view_page.dart';

class StreetViewRequest {
  const StreetViewRequest({required this.buildingId, this.sceneId, this.entry});
  final String buildingId;
  final String? sceneId;
  final GeoPoint? entry;
}

abstract class _CampusStreetViewPageInput extends StatelessWidget {
  const _CampusStreetViewPageInput({
    super.key,
    required this.request,
    required this.placeName,
  });
  final StreetViewRequest request;
  final String placeName;
}
