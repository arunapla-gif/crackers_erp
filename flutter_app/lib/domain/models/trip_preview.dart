import 'package:crackers_erp/domain/models/json_helpers.dart';

/// Where a trip's freight would go, as worked out by the server.
class TripFreightPart {
  TripFreightPart.fromJson(Map<String, dynamic> json)
    : godownName = '${json['godownName'] ?? ''}',
      qty = parseQty(json['qty']),
      added = parseDouble(json['added']),
      movedBy = parseOptionalString(json['movedBy']),
      rateBefore = parseDouble(json['rateBefore']),
      rateAfter = parseDouble(json['rateAfter']);

  final String godownName;
  final num qty;
  final double added;

  /// Transfer that took the goods here; null when they were never moved.
  final String? movedBy;
  final double rateBefore;
  final double rateAfter;
}

class TripFreightLine {
  TripFreightLine.fromJson(Map<String, dynamic> json)
    : number = '${json['number'] ?? ''}',
      product = '${json['product'] ?? ''}',
      share = parseDouble(json['share']),
      notAdded = parseDouble(json['notAdded']),
      notAddedQty = parseQty(json['notAddedQty']),
      parts = [
        for (final part in (json['parts'] as List? ?? const []))
          TripFreightPart.fromJson(part as Map<String, dynamic>),
      ];

  final String number;
  final String product;
  final double share;
  final double notAdded;
  final num notAddedQty;
  final List<TripFreightPart> parts;
}

class InwardTripPreview {
  InwardTripPreview.fromJson(Map<String, dynamic> json)
    : totalCharge = parseDouble(json['totalCharge']),
      added = parseDouble(json['added']),
      notAdded = parseDouble(json['notAdded']),
      lines = [
        for (final line in (json['lines'] as List? ?? const []))
          TripFreightLine.fromJson(line as Map<String, dynamic>),
      ];

  final double totalCharge;
  final double added;
  final double notAdded;
  final List<TripFreightLine> lines;
}
