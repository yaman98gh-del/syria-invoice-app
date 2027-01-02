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
      errors.add('الكمية يجب أن تكون أكبر من صفر.');
    }
    if (sellPrice < 0) {
      errors.add('سعر المبيع لا يمكن أن يكون سالباً.');
    }

    if (serialNumbers.isNotEmpty) {
      final seenInBatch = <String>{};
      for (final raw in serialNumbers) {
        final normalized = raw.trim().toUpperCase();
        if (normalized.isEmpty) continue;
        if (!seenInBatch.add(normalized)) {
          errors.add('تم تكرار المعرّف ($normalized) ضمن نفس الإدخال.');
        }
        if (existingSerialsInWarehouse.contains(normalized)) {
          errors.add('المعرّف ($normalized) مسجل مسبقاً في المخزن.');
        }
      }
    }

    final expiry = (attributes['expiryDate'] ?? '').trim();
    final typeName = (industryType ?? '').toString();
    if (expiry.isEmpty && typeName.contains('pharmacy')) {
      warnings.add('يُفضل إدخال تاريخ الصلاحية لتفعيل قاعدة FEFO.');
    }

    final loss = double.tryParse((attributes['roastLossPercent'] ?? '').trim());
    if (loss != null && (loss < 0 || loss > 45)) {
      warnings.add('نسبة هالك التحميص ($loss%) خارج النطاق المعتاد.');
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
      errors.add('كمية الفاتورة يجب أن تكون أكبر من صفر.');
    }
    if (quantity > availableQuantity) {
      errors.add('الكمية المطلوبة تتجاوز الرصيد المتوفر في المخزن.');
    }

    final serial = (serialNumber ?? '').trim().toUpperCase();
    if (serial.isNotEmpty && alreadySoldSerials.contains(serial)) {
      errors.add('الرقم التسلسلي / IMEI ($serial) تم بيعه مسبقاً.');
    }

    final typeName = (industryType ?? '').toString();
    if (meta.isEmpty && typeName.contains('mobileShop')) {
      warnings.add('يفضل إرفاق بيانات الجهاز (IMEI) للفاتورة.');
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
