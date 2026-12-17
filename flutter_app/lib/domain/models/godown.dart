import 'json_helpers.dart';

class Godown {
  const Godown({
    required this.id,
    required this.name,
    this.status = 'Active',
    this.stockLines = 0,
    this.totalQty = 0,
    this.isProtected = false,
    this.canDelete = false,
  });

  final int id;
  final String name;
  final String status;
  final int stockLines;
  final int totalQty;
  final bool isProtected;
  final bool canDelete;

  bool get isActive => status.toLowerCase() != 'inactive';
  bool get isSystemProtected =>
      isProtected || name.trim().toLowerCase() == 'factory ready stock';

  factory Godown.fromJson(Map<String, dynamic> json) {
    final parsedName = (json['name'] ?? '').toString().trim();
    return Godown(
      id: parseInt(json['id']),
      name: parsedName,
      status: parseOptionalString(json['status']) ?? 'Active',
      stockLines: parseInt(json['stockLines']),
      totalQty: parseInt(json['totalQty']),
      isProtected:
          json['isProtected'] == true ||
          parsedName.toLowerCase() == 'factory ready stock',
      canDelete: json['canDelete'] == true,
    );
  }

  Map<String, dynamic> toPayload() {
    return {
      if (id > 0) 'id': id,
      'name': name.trim(),
      'status': status,
    };
  }
}

