import 'dart:core';

class IndustryValidationResult {
  final bool isValid;
  final List<String> errors;
  final List<String> warnings;

  IndustryValidationResult({
    required this.isValid,
    List<String>? errors,
    List<String>? warnings,
  })  : errors = List.unmodifiable(errors ?? const <String>[]),
        warnings = List.unmodifiable(warnings ?? const <String>[]);
}

class IndustryStockService {
  const IndustryStockService();

  IndustryValidationResult validateStockEntry({
    dynamic industryType,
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
    if (expiry.isEmpty && industryType.toString().contains('pharmacy')) {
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
    dynamic industryType,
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

    if (meta.isEmpty && industryType.toString().contains('mobileShop')) {
      warnings.add('يفضل إرفاق بيانات الجهاز (IMEI) للفاتورة.');
    }

    return IndustryValidationResult(
      isValid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  List> sortBatchesByFefo(
    List> batches,
  ) {
    final copy = batches.map((e) => Map<String, dynamic>.from(e)).toList();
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
