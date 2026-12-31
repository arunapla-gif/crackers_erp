import 'package:flutter/services.dart';

import 'package:crackers_erp/domain/models/json_helpers.dart';

/// Digits only, plus up to 3 decimals for units that can be split.
List<TextInputFormatter> qtyFormatters(String unit) => [
  FilteringTextInputFormatter.allow(
    allowsFraction(unit) ? RegExp(r'^\d*\.?\d{0,3}') : RegExp(r'^\d*'),
  ),
];
