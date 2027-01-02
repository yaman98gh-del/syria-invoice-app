import 'package:flutter/material.dart';
import 'industry_type.dart';

/// طريقة تتبع المخزون الأساسية لكل مهنة
enum StockTrackingMode {
  simple,         // كمية ووحدة واحدة (نشاط عام)
  weightAndLoss,  // أوزان + نسبة هالك تحميص/تقشير (محمصة)
  imeiAndSerial,  // أرقام IMEI / سيريال / كفالة (موبايلات، لابتوبات، أجهزة)
  variants,       // مصفوفة ألوان × قياسات (ألبسة وأحذية)
  batchExpiry,    // دفعات/تشغيلات + تواريخ صلاحية FEFO (صيدلية، سوبر ماركت)
  compositeUnits, // وحدات مركبة + نقل/أبعاد (مواد بناء وخردوات)
}

/// أنواع الحقول المتخصصة داخل الفاتورة أو الجرد
enum IndustryFieldKey {
  imei,
  serialNumber,
  condition,
  warrantyDays,
  weightGrams,
  roastLossPercent,
  color,
  size,
  batchNumber,
  expiryDate,
  unitType,
  deliveryFee,
  specsSummary,
}

/// تعريف إجراء سريع في شاشة الكاشير/البيع
class PosQuickActionSpec {
  final String id;
  final String labelAr;
  final IconData icon;
  final double? presetWeightGrams;
  final bool requiresScanner;

  const PosQuickActionSpec({
    required this.id,
    required this.labelAr,
    required this.icon,
    this.presetWeightGrams,
    this.requiresScanner = false,
  });
}

/// عقد التخصيص الكامل لمهنة واحدة
class IndustryProfile {
  final IndustryType type;
  final String titleAr;
  final String subtitleAr;
  final Color primaryColor;
  final IconData icon;

  // المصطلحات في الواجهة
  final String itemLabelAr;
  final String identifierLabelAr;
  final String stockTabLabelAr;
  final String posTabLabelAr;
  final String invoiceTabLabelAr;

  // سلوك المخزون والجرد
  final StockTrackingMode trackingMode;
  final bool strictUniqueIdentifiers; // منع تكرار IMEI / Batch غير المسموح
  final bool enforceFefoExpiry;        // أولوية الأقرب انتهاءً في الصرف
  final bool supportsWarranty;
  final bool supportsVariants;
  final bool supportsWeightScale;

  // الحقول الإلزامية والأدوات السريعة
  final Set<IndustryFieldKey> requiredInvoiceFields;
  final List<PosQuickActionSpec> posQuickActions;
  final List<String> stocktakeChecklistAr;

  const IndustryProfile({
    required this.type,
    required this.titleAr,
    required this.subtitleAr,
    required this.primaryColor,
    required this.icon,
    required this.itemLabelAr,
    required this.identifierLabelAr,
    required this.stockTabLabelAr,
    required this.posTabLabelAr,
    required this.invoiceTabLabelAr,
    required this.trackingMode,
    required this.requiredInvoiceFields,
    required this.posQuickActions,
    required this.stocktakeChecklistAr,
    this.strictUniqueIdentifiers = false,
    this.enforceFefoExpiry = false,
    this.supportsWarranty = false,
    this.supportsVariants = false,
    this.supportsWeightScale = false,
  });
}
