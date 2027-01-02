import '../core/industry/industry_engine.dart';
import '../core/industry/industry_profile.dart';
import '../core/industry/industry_registry.dart';
import '../core/industry/industry_type.dart';

class IndustryValidationResult {
  final bool isValid;
  final List<String> errors;
  final List<String> warnings;

  const IndustryValidationResult({
    required this.isValid,
    this.errors = const [],
    this.warnings = const [],
  });
}

class IndustryStockService {
  const IndustryStockService();

  /// التحقق من صحة بيانات إدخال صنف أو زيادة مخزون وفق المهنة
  IndustryValidationResult validateStockEntry({
    IndustryType? industryType,
    required double quantity,
    required double sellPrice,
    List<String> serialNumbers = const [],
    Set<String> existingSerialsInWarehouse = const {},
    Map<String, String> attributes = const {},
  }) {
    final type = industryType ?? IndustrySessionController.instance.activeType;
    final profile = IndustryRegistry.of(type);
    final errors = <String>[];
    final warnings = <String>[];

    if (quantity <= 0) {
      errors.add('الكمية يجب أن تكون أكبر من صفر.');
    }
    if (sellPrice < 0) {
      errors.add('سعر المبيع لا يمكن أن يكون سالباً.');
    }

    if (profile.strictUniqueIdentifiers && serialNumbers.isNotEmpty) {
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

    if (profile.enforceFefoExpiry) {
      final expiry = (attributes['expiryDate'] ?? '').trim();
      if (expiry.isEmpty && type == IndustryType.pharmacy) {
        warnings.add('يُفضل إدخال تاريخ الصلاحية لتفعيل قاعدة FEFO.');
      }
    }

    if (profile.trackingMode == StockTrackingMode.weightAndLoss) {
      final loss =
          double.tryParse((attributes['roastLossPercent'] ?? '').trim());
      if (loss != null && (loss < 0 || loss > 45)) {
        warnings.add('نسبة هالك التحميص ($loss%) خارج النطاق المعتاد.');
      }
    }

    return IndustryValidationResult(
      isValid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  /// التحقق من جاهزية سطر الفاتورة قبل الحفظ والخصم من المخزون
  IndustryValidationResult validateInvoiceLine({
    IndustryType? industryType,
    required double quantity,
    required double availableQuantity,
    String? serialNumber,
    Set<String> alreadySoldSerials = const {},
    Map<String, dynamic> meta = const {},
  }) {
    final type = industryType ?? IndustrySessionController.instance.activeType;
    final profile = IndustryRegistry.of(type);
    final errors = <String>[];
    final warnings = <String>[];

    if (quantity <= 0) {
      errors.add('كمية الفاتورة يجب أن تكون أكبر من صفر.');
    }
    if (quantity > availableQuantity) {
      errors.add('الكمية المطلوبة تتجاوز الرصيد المتوفر في المخزن.');
    }

    final metaError =
        IndustrySessionController.instance.validateInvoiceLineMeta(meta);
    if (metaError != null && profile.strictUniqueIdentifiers) {
      warnings.add(metaError);
    }

    final serial = (serialNumber ?? '').trim().toUpperCase();
    if (serial.isNotEmpty &&
        profile.strictUniqueIdentifiers &&
        alreadySoldSerials.contains(serial)) {
      errors.add('الرقم التسلسلي / IMEI ($serial) تم بيعه مسبقاً.');
    }

    return IndustryValidationResult(
      isValid: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  /// ترتيب الدفعات/التشغيلات حسب FEFO (الأقرب انتهاءً أولاً)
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
