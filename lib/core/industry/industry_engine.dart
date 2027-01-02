import 'package:flutter/material.dart';
import 'industry_profile.dart';
import 'industry_registry.dart';
import 'industry_type.dart';

/// حالة الجلسة النشطة للفرع والمهنة على الجهاز الحالي
class IndustrySessionState {
  final String branchId;
  final String branchName;
  final IndustryType industryType;
  final bool isOwner;
  final String? activatedDeviceId;

  const IndustrySessionState({
    required this.branchId,
    required this.branchName,
    required this.industryType,
    required this.isOwner,
    this.activatedDeviceId,
  });

  factory IndustrySessionState.initialOwner() {
    return const IndustrySessionState(
      branchId: 'main_branch',
      branchName: 'المخزن الرئيسي',
      industryType: IndustryType.general,
      isOwner: true,
    );
  }

  IndustrySessionState copyWith({
    String? branchId,
    String? branchName,
    IndustryType? industryType,
    bool? isOwner,
    String? activatedDeviceId,
  }) {
    return IndustrySessionState(
      branchId: branchId ?? this.branchId,
      branchName: branchName ?? this.branchName,
      industryType: industryType ?? this.industryType,
      isOwner: isOwner ?? this.isOwner,
      activatedDeviceId: activatedDeviceId ?? this.activatedDeviceId,
    );
  }
}

/// المتحكم المركزي الذي يضبط الواجهة والجرد والفوترة حسب المهنة
class IndustrySessionController extends ChangeNotifier {
  IndustrySessionController._();
  static final IndustrySessionController instance = IndustrySessionController._();

  IndustrySessionState _state = IndustrySessionState.initialOwner();

  IndustrySessionState get state => _state;
  IndustryType get activeType => _state.industryType;
  String get activeBranchId => _state.branchId;
  String get activeBranchName => _state.branchName;
  bool get isOwner => _state.isOwner;
  IndustryProfile get profile => IndustryRegistry.of(_state.industryType);

  /// تفعيل الجهاز وربطه بفرع ومهنة محددة (تُستدعى من mother_device_service / activation_gate)
  void bindActivatedDevice({
    required String branchId,
    required String branchName,
    required IndustryType industryType,
    required bool isOwner,
    String? deviceId,
  }) {
    _state = IndustrySessionState(
      branchId: branchId,
      branchName: branchName,
      industryType: industryType,
      isOwner: isOwner,
      activatedDeviceId: deviceId,
    );
    notifyListeners();
  }

  /// تبديل الفرع/المهنة (مسموح للمالك فقط)
  bool switchBranchAsOwner({
    required String branchId,
    required String branchName,
    required IndustryType industryType,
  }) {
    if (!_state.isOwner) return false;
    _state = _state.copyWith(
      branchId: branchId,
      branchName: branchName,
      industryType: industryType,
    );
    notifyListeners();
    return true;
  }

  /// التحقق هل الحقل مطلوب في فاتورة هذه المهنة
  bool isFieldRequired(IndustryFieldKey field) {
    return profile.requiredInvoiceFields.contains(field);
  }

  /// التحقق السريع من صحة سطر الفاتورة قبل الحفظ حسب قواعد المهنة
  String? validateInvoiceLineMeta(Map<String, dynamic> meta) {
    for (final field in profile.requiredInvoiceFields) {
      final value = meta[field.name];
      if (value == null || value.toString().trim().isEmpty) {
        return 'حقل إلزامي ناقص لمهنة (${profile.titleAr}): ${_fieldLabelAr(field)}';
      }
    }
    return null;
  }

  String _fieldLabelAr(IndustryFieldKey field) {
    switch (field) {
      case IndustryFieldKey.imei:
        return 'رقم IMEI';
      case IndustryFieldKey.serialNumber:
        return 'الرقم التسلسلي (Serial)';
      case IndustryFieldKey.condition:
        return 'حالة الجهاز (جديد/مستعمل)';
      case IndustryFieldKey.warrantyDays:
        return 'مدة الكفالة';
      case IndustryFieldKey.weightGrams:
        return 'الوزن بالغرام';
      case IndustryFieldKey.roastLossPercent:
        return 'نسبة هالك التحميص';
      case IndustryFieldKey.color:
        return 'اللون';
      case IndustryFieldKey.size:
        return 'القياس';
      case IndustryFieldKey.batchNumber:
        return 'رقم التشغيلة (Batch)';
      case IndustryFieldKey.expiryDate:
        return 'تاريخ الصلاحية';
      case IndustryFieldKey.unitType:
        return 'الوحدة';
      case IndustryFieldKey.deliveryFee:
        return 'أجور النقل/التحميل';
      case IndustryFieldKey.specsSummary:
        return 'المواصفات الفنية';
    }
  }
}
