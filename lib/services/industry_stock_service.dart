typedef BatchMap = Map<String, dynamic>;

class IndustryValidationResult {
  final bool isValid;
  final List<String> errors;
  final List<String> warnings;

  const IndustryValidationResult({
    required this.isValid,
    this.errors = const <String>[],
    this.warnings = const <String>[],
  });
}

class IndustryStockService {
  const IndustryStockService();

  static const String _errQtyPositive =
      '\u0627\u0644\u0643\u0645\u064a\u0629 \u064a\u062c\u0628 \u0623\u0646 \u062a\u0643\u0648\u0646 \u0623\u0643\u0628\u0631 \u0645\u0646 \u0635\u0641\u0631.';
  static const String _errPriceNegative =
      '\u0633\u0639\u0631 \u0627\u0644\u0645\u0628\u064a\u0639 \u0644\u0627 \u064a\u0645\u0643\u0646 \u0623\u0646 \u064a\u0643\u0648\u0646 \u0633\u0627\u0644\u0628\u0627\u064b.';
  static const String _warnExpiryFefo =
      '\u064a\u064f\u0641\u0636\u0644 \u0625\u062f\u062e\u0627\u0644 \u062a\u0627\u0631\u064a\u062e \u0627\u0644\u0635\u0644\u0627\u062d\u064a\u0629 \u0644\u062a\u0641\u0639\u064a\u0644 \u0642\u0627\u0639\u062f\u0629 FEFO.';
  static const String _errLineQtyPositive =
      '\u0643\u0645\u064a\u0629 \u0627\u0644\u0641\u0627\u062a\u0648\u0631\u0629 \u064a\u062c\u0628 \u0623\u0646 \u062a\u0643\u0648\u0646 \u0623\u0643\u0628\u0631 \u0645\u0646 \u0635\u0641\u0631.';
  static const String _errLineQtyExceeds =
      '\u0627\u0644\u0643\u0645\u064a\u0629 \u0627\u0644\u0645\u0637\u0644\u0648\u0628\u0629 \u062a\u062a\u062c\u0627\u0648\u0632 \u0627\u0644\u0631\u0635\u064a\u062f \u0627\u0644\u0645\u062a\u0648\u0641\u0631 \u0641\u064a \u0627\u0644\u0645\u062e\u0632\u0646.';
  static const String _warnMobileMeta =
      '\u064a\u0641\u0636\u0644 \u0625\u0631\u0641\u0627\u0642 \u0628\u064a\u0627\u0646\u0627\u062a \u0627\u0644\u062c\u0647\u0627\u0632 (IMEI) \u0644\u0644\u0641\u0627\u062a\u0648\u0631\u0629.';

  IndustryValidationResult validateStockEntry({
    Object? industryType,
    required double quantity,
    required double sellPrice,
    List<String> serialNumbers = const <String>[],
    Set<String> existingSerialsInWarehouse = const <String>{},
    Map<String, String> attributes = const <String, String>{},
  }) {
    final errors = <String>[];
    final warnings = <String>[];

    if (quantity <= 0) {
      errors.add(_errQtyPositive);
    }
    if (sellPrice < 0) {
      errors.add(_errPriceNegative);
    }

    if (serialNumbers.isNotEmpty) {
      final seenInBatch = <String>{};
      for (final raw in serialNumbers) {
        final normalized = raw.trim().toUpperCase();
        if (normalized.isEmpty) continue;
        if (!seenInBatch.add(normalized)) {
          errors.add('Duplicate ID: $normalized');
        }
        if (existingSerialsInWarehouse.contains(normalized)) {
          errors.add('Existing ID: $normalized');
        }
      }
    }

    final expiry = (attributes['expiryDate'] ?? '').trim();
    final typeName = (industryType ?? '').toString();
    if (expiry.isEmpty && typeName.contains('pharmacy')) {
      warnings.add(_warnExpiryFefo);
    }

    final loss = double.tryParse((attributes['roastLossPercent'] ?? '').trim());
    if (loss != null && (loss < 0 || loss > 45)) {
      warnings.add('Roast loss out of range: $loss%');
    }

    return IndustryValidationResult(
      isValid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  IndustryValidationResult validateInvoiceLine({
    Object? industryType,
    required double quantity,
    required double availableQuantity,
    String? serialNumber,
    Set<String> alreadySoldSerials = const <String>{},
    Map<String, dynamic> meta = const <String, dynamic>{},
  }) {
    final errors = <String>[];
    final warnings = <String>[];

    if (quantity <= 0) {
      errors.add(_errLineQtyPositive);
    }
    if (quantity > availableQuantity) {
      errors.add(_errLineQtyExceeds);
    }

    final serial = (serialNumber ?? '').trim().toUpperCase();
    if (serial.isNotEmpty && alreadySoldSerials.contains(serial)) {
      errors.add('Duplicate serial/IMEI: $serial');
    }

    final typeName = (industryType ?? '').toString();
    if (meta.isEmpty && typeName.contains('mobileShop')) {
      warnings.add(_warnMobileMeta);
    }

    return IndustryValidationResult(
      isValid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  List<BatchMap> sortBatchesByFefo(List<BatchMap> batches) {
    final copy = <BatchMap>[];
    for (final entry in batches) {
      copy.add(BatchMap.from(entry));
    }
    copy.sort((a, b) {
      final da = DateTime.tryParse((a['expiryDate'] ?? '').toString());
      final db = DateTime.tryParse((b['expiryDate'] ?? '').toString());
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    return copy;
  }
}
