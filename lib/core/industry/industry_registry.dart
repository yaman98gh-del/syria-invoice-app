import 'package:flutter/material.dart';
import 'industry_profile.dart';
import 'industry_type.dart';

class IndustryRegistry {
  static final Map<IndustryType, IndustryProfile> _profiles = {
    IndustryType.general: const IndustryProfile(
      type: IndustryType.general,
      titleAr: 'نشاط عام / حر',
      subtitleAr: 'بيع سريع، جرد مبسط، وفواتير مرنة',
      primaryColor: Color(0xFF2E6F40),
      icon: Icons.storefront_outlined,
      itemLabelAr: 'صنف',
      identifierLabelAr: 'رمز الصنف / باركود',
      stockTabLabelAr: 'المخزون والجرد',
      posTabLabelAr: 'نقطة البيع',
      invoiceTabLabelAr: 'الفواتير',
      trackingMode: StockTrackingMode.simple,
      requiredInvoiceFields: {
        IndustryFieldKey.unitType,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_barcode',
          labelAr: 'مسح باركود',
          icon: Icons.qr_code_scanner,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'مطابقة الرصيد الفعلي مع الدفتري',
        'مراجعة الأصناف منخفضة الكمية',
      ],
    ),
    IndustryType.roastery: const IndustryProfile(
      type: IndustryType.roastery,
      titleAr: 'محمصة / بن ومكسرات',
      subtitleAr: 'أوزان سريعة، خلطات، وهالك التحميص',
      primaryColor: Color(0xFF6D4C41),
      icon: Icons.local_cafe_outlined,
      itemLabelAr: 'محصول / خلطة',
      identifierLabelAr: 'كود الخلطة',
      stockTabLabelAr: 'أرصدة الميزان',
      posTabLabelAr: 'البيع بالوزن',
      invoiceTabLabelAr: 'فواتير التحميص',
      trackingMode: StockTrackingMode.weightAndLoss,
      supportsWeightScale: true,
      requiredInvoiceFields: {
        IndustryFieldKey.weightGrams,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'w_100',
          labelAr: '100g',
          icon: Icons.scale_outlined,
          presetWeightGrams: 100,
        ),
        PosQuickActionSpec(
          id: 'w_250',
          labelAr: '250g',
          icon: Icons.scale_outlined,
          presetWeightGrams: 250,
        ),
        PosQuickActionSpec(
          id: 'w_500',
          labelAr: '500g',
          icon: Icons.scale_outlined,
          presetWeightGrams: 500,
        ),
        PosQuickActionSpec(
          id: 'w_1000',
          labelAr: '1kg',
          icon: Icons.scale_outlined,
          presetWeightGrams: 1000,
        ),
      ],
      stocktakeChecklistAr: [
        'تسجيل هالك التحميص والتقشير',
        'فحص فروقات الميزان اليومية',
      ],
    ),
    IndustryType.mobileShop: const IndustryProfile(
      type: IndustryType.mobileShop,
      titleAr: 'متجر موبايلات وإكسسوارات',
      subtitleAr: 'تتبع IMEI، حالة الجهاز، وكفالة البيع',
      primaryColor: Color(0xFF1565C0),
      icon: Icons.smartphone_outlined,
      itemLabelAr: 'جهاز / إكسسوار',
      identifierLabelAr: 'IMEI / Serial',
      stockTabLabelAr: 'جرد IMEI والقطع',
      posTabLabelAr: 'بيع الأجهزة',
      invoiceTabLabelAr: 'فواتير الكفالة',
      trackingMode: StockTrackingMode.imeiAndSerial,
      strictUniqueIdentifiers: true,
      supportsWarranty: true,
      requiredInvoiceFields: {
        IndustryFieldKey.imei,
        IndustryFieldKey.condition,
        IndustryFieldKey.warrantyDays,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_imei',
          labelAr: 'مسح IMEI',
          icon: Icons.qr_code_2,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'منع تكرار رقم IMEI أو بيعه مرتين',
        'مطابقة الإكسسوارات والواقيات',
      ],
    ),
    IndustryType.laptopComputer: const IndustryProfile(
      type: IndustryType.laptopComputer,
      titleAr: 'متجر لابتوبات وكمبيوتر',
      subtitleAr: 'سيريالات، مواصفات، وكفالة صيانة',
      primaryColor: Color(0xFF00695C),
      icon: Icons.laptop_mac_outlined,
      itemLabelAr: 'جهاز / قطعة',
      identifierLabelAr: 'Service Tag / Serial',
      stockTabLabelAr: 'جرد الأجهزة',
      posTabLabelAr: 'بيع الحواسيب',
      invoiceTabLabelAr: 'فواتير المواصفات',
      trackingMode: StockTrackingMode.imeiAndSerial,
      strictUniqueIdentifiers: true,
      supportsWarranty: true,
      requiredInvoiceFields: {
        IndustryFieldKey.serialNumber,
        IndustryFieldKey.specsSummary,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_serial',
          labelAr: 'مسح سيريال',
          icon: Icons.qr_code_scanner,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'مطابقة السيريال والمواصفات الفعلية',
        'جرد الشواحن والبطاريات والقطع',
      ],
    ),
    IndustryType.homeAppliances: const IndustryProfile(
      type: IndustryType.homeAppliances,
      titleAr: 'أدوات منزلية وكهربائية',
      subtitleAr: 'موديلات، كفالة وكيل، وملحقات',
      primaryColor: Color(0xFF37474F),
      icon: Icons.kitchen_outlined,
      itemLabelAr: 'جهاز كهربائي',
      identifierLabelAr: 'رقم الموديل / الكفالة',
      stockTabLabelAr: 'جرد الأجهزة',
      posTabLabelAr: 'بيع وكفالة',
      invoiceTabLabelAr: 'فواتير الكفالة',
      trackingMode: StockTrackingMode.imeiAndSerial,
      supportsWarranty: true,
      requiredInvoiceFields: {
        IndustryFieldKey.serialNumber,
        IndustryFieldKey.warrantyDays,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_model',
          labelAr: 'مسح موديل',
          icon: Icons.qr_code_scanner,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'فحص سلامة الكراتين والملحقات',
        'مراجعة بطاقات الكفالة',
      ],
    ),
    IndustryType.supermarket: const IndustryProfile(
      type: IndustryType.supermarket,
      titleAr: 'سوبر ماركت / بقالة',
      subtitleAr: 'باركود سريع، مرتجعات، وصلاحية FEFO',
      primaryColor: Color(0xFF2E7D32),
      icon: Icons.shopping_cart_outlined,
      itemLabelAr: 'مادة غذائية',
      identifierLabelAr: 'باركود / دفعة',
      stockTabLabelAr: 'جرد وصلاحيات',
      posTabLabelAr: 'الكاشير السريع',
      invoiceTabLabelAr: 'إيصالات البيع',
      trackingMode: StockTrackingMode.batchExpiry,
      enforceFefoExpiry: true,
      requiredInvoiceFields: {
        IndustryFieldKey.unitType,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'continuous_scan',
          labelAr: 'مسح متواصل',
          icon: Icons.barcode_reader,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'فرز المواد الأقرب لانتهاء الصلاحية',
        'رصد نواقص الرفوف اليومية',
      ],
    ),
    IndustryType.apparelFootwear: const IndustryProfile(
      type: IndustryType.apparelFootwear,
      titleAr: 'ألبسة وأحذية',
      subtitleAr: 'مصفوفة لون × قياس وسياسة تبديل',
      primaryColor: Color(0xFF6A1B9A),
      icon: Icons.checkroom_outlined,
      itemLabelAr: 'موديل',
      identifierLabelAr: 'كود الموديل',
      stockTabLabelAr: 'جرد القياسات',
      posTabLabelAr: 'بيع وتبديل',
      invoiceTabLabelAr: 'فواتير الألبسة',
      trackingMode: StockTrackingMode.variants,
      supportsVariants: true,
      requiredInvoiceFields: {
        IndustryFieldKey.color,
        IndustryFieldKey.size,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_sku',
          labelAr: 'مسح كود',
          icon: Icons.qr_code_scanner,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'مراجعة توازن الألوان والقياسات',
        'حصر الموديلات الراكدة',
      ],
    ),
    IndustryType.pharmacy: const IndustryProfile(
      type: IndustryType.pharmacy,
      titleAr: 'صيدلية ومستلزمات طبية',
      subtitleAr: 'تشغيلات Batch، صلاحية FEFO، وبدائل',
      primaryColor: Color(0xFFC62828),
      icon: Icons.medication_outlined,
      itemLabelAr: 'مستحضر طبي',
      identifierLabelAr: 'Batch / Lot + Expiry',
      stockTabLabelAr: 'جرد التشغيلات',
      posTabLabelAr: 'صرف الأدوية',
      invoiceTabLabelAr: 'فواتير الصرف',
      trackingMode: StockTrackingMode.batchExpiry,
      strictUniqueIdentifiers: true,
      enforceFefoExpiry: true,
      requiredInvoiceFields: {
        IndustryFieldKey.batchNumber,
        IndustryFieldKey.expiryDate,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'scan_batch',
          labelAr: 'مسح تشغيلة',
          icon: Icons.qr_code_2,
          requiresScanner: true,
        ),
      ],
      stocktakeChecklistAr: [
        'استبعاد التشغيلات المنتهية فوراً',
        'الالتزام بصرف FEFO للأقرب انتهاءً',
      ],
    ),
    IndustryType.buildingMaterials: const IndustryProfile(
      type: IndustryType.buildingMaterials,
      titleAr: 'مواد بناء وخردوات',
      subtitleAr: 'وحدات مركبة، حاسبة كميات، وأجور نقل',
      primaryColor: Color(0xFFEF6C00),
      icon: Icons.construction_outlined,
      itemLabelAr: 'مادة إنشائية',
      identifierLabelAr: 'كود المادة / الوحدة',
      stockTabLabelAr: 'جرد المستودع',
      posTabLabelAr: 'فواتير المقاولين',
      invoiceTabLabelAr: 'فواتير النقل',
      trackingMode: StockTrackingMode.compositeUnits,
      requiredInvoiceFields: {
        IndustryFieldKey.unitType,
        IndustryFieldKey.deliveryFee,
      },
      posQuickActions: [
        PosQuickActionSpec(
          id: 'calc_load',
          labelAr: 'حاسبة تحميل',
          icon: Icons.calculate_outlined,
        ),
      ],
      stocktakeChecklistAr: [
        'مطابقة الأكياس والأطوال والربطات',
        'مراجعة عجز التحميل والتنزيل',
      ],
    ),
  };

  static IndustryProfile of(IndustryType type) =>
      _profiles[type] ?? _profiles[IndustryType.general]!;
}
