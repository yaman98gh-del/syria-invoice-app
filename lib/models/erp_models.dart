import 'dart:convert';

/// أنواع المهن والأنشطة التجارية المدعومة في التطبيق
enum BusinessVertical {
  general('general', 'نشاط عام / حر'),
  roastery('roastery', 'محمصة / بن ومكسرات'),
  mobileStore('mobile_store', 'متجر موبايلات وإكسسوارات'),
  laptopStore('laptop_store', 'متجر لابتوبات وكمبيوتر'),
  homeAppliances('home_appliances', 'أدوات منزلية وكهربائية'),
  supermarket('supermarket', 'سوبر ماركت / بقالة'),
  clothing('clothing', 'ألبسة وأحذية'),
  pharmacy('pharmacy', 'صيدلية ومستلزمات طبية'),
  hardware('hardware', 'مواد بناء وخردوات');

  final String id;
  final String label;
  const BusinessVertical(this.id, this.label);

  static BusinessVertical fromId(String? id) {
    return BusinessVertical.values.firstWhere(
      (e) => e.id == id,
      orElse: () => BusinessVertical.general,
    );
  }
}

/// وحدات القياس المتوفرة حسب المهنة
enum UnitType {
  piece('piece', 'قطعة', false),
  gram('gram', 'غرام', true),
  kilogram('kg', 'كغ', true),
  box('box', 'علبة / كرتون', false),
  pack('pack', 'حزمة / ربطة', false),
  liter('liter', 'لتر', true),
  meter('meter', 'متر', true);

  final String id;
  final String label;
  final bool allowFractions;
  const UnitType(this.id, this.label, this.allowFractions);

  static UnitType fromId(String? id) {
    return UnitType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => UnitType.piece,
    );
  }
}

/// تعريف الحقول الديناميكية التي تظهر في شاشة "إضافة/تعديل صنف" حسب المهنة
class CustomFieldSchema {
  final String key;
  final String label;
  final String hint;
  final bool isRequired;
  final bool isDate;
  final bool isSerialOrImei;

  const CustomFieldSchema({
    required this.key,
    required this.label,
    this.hint = '',
    this.isRequired = false,
    this.isDate = false,
    this.isSerialOrImei = false,
  });
}

/// قالب المهنة: يحدد الوحدات الافتراضية، الحقول الإضافية، وسلوك الفاتورة
class BusinessTemplate {
  final BusinessVertical vertical;
  final UnitType defaultUnit;
  final List<UnitType> allowedUnits;
  final List<CustomFieldSchema> extraFields;
  final bool requireSerialPerUnit;
  final bool trackExpiryDate;
  final bool supportWarranty;
  final bool supportScaleWeight;

  const BusinessTemplate({
    required this.vertical,
    required this.defaultUnit,
    required this.allowedUnits,
    required this.extraFields,
    this.requireSerialPerUnit = false,
    this.trackExpiryDate = false,
    this.supportWarranty = false,
    this.supportScaleWeight = false,
  });

  static BusinessTemplate forVertical(BusinessVertical vertical) {
    switch (vertical) {
      case BusinessVertical.roastery:
        return const BusinessTemplate(
          vertical: BusinessVertical.roastery,
          defaultUnit: UnitType.kilogram,
          allowedUnits: [UnitType.kilogram, UnitType.gram, UnitType.pack],
          supportScaleWeight: true,
          trackExpiryDate: true,
          extraFields: [
            CustomFieldSchema(
              key: 'roast_level',
              label: 'درجة التحميص / النوع',
              hint: 'مثال: وسط، غامق، اكسترا، مملح',
            ),
            CustomFieldSchema(
              key: 'origin',
              label: 'المنشأ / المصدر',
              hint: 'مثال: برازيلي، كولومبي، حلبي',
            ),
            CustomFieldSchema(
              key: 'expiry_date',
              label: 'تاريخ الانتهاء',
              hint: 'YYYY-MM-DD',
              isDate: true,
            ),
          ],
        );

      case BusinessVertical.mobileStore:
        return const BusinessTemplate(
          vertical: BusinessVertical.mobileStore,
          defaultUnit: UnitType.piece,
          allowedUnits: [UnitType.piece, UnitType.box],
          requireSerialPerUnit: true,
          supportWarranty: true,
          extraFields: [
            CustomFieldSchema(
              key: 'imei',
              label: 'رقم IMEI / السيريال',
              hint: '15 رقم تسلسلي للجهاز',
              isSerialOrImei: true,
            ),
            CustomFieldSchema(
              key: 'storage_ram',
              label: 'السعة والرام',
              hint: 'مثال: 256GB / 8GB RAM',
            ),
            CustomFieldSchema(
              key: 'color',
              label: 'اللون',
              hint: 'مثال: أسود، تيتانيوم',
            ),
            CustomFieldSchema(
              key: 'warranty_months',
              label: 'مدة الكفالة (بالأشهر)',
              hint: 'مثال: 12',
            ),
          ],
        );

      case BusinessVertical.laptopStore:
        return const BusinessTemplate(
          vertical: BusinessVertical.laptopStore,
          defaultUnit: UnitType.piece,
          allowedUnits: [UnitType.piece, UnitType.box],
          requireSerialPerUnit: true,
          supportWarranty: true,
          extraFields: [
            CustomFieldSchema(
              key: 'serial_number',
              label: 'الرقم التسلسلي (S/N)',
              hint: 'Service Tag / Serial',
              isSerialOrImei: true,
            ),
            CustomFieldSchema(
              key: 'specs',
              label: 'المواصفات (معالج / رام / هارد / كرت)',
              hint: 'مثال: Core i7-13700H / 16GB / 512GB SSD',
            ),
            CustomFieldSchema(
              key: 'condition',
              label: 'الحالة',
              hint: 'جديد / كفالة / مستعمل نظيف',
            ),
            CustomFieldSchema(
              key: 'warranty_months',
              label: 'مدة الكفالة (بالأشهر)',
              hint: 'مثال: 12',
            ),
          ],
        );

      case BusinessVertical.homeAppliances:
        return const BusinessTemplate(
          vertical: BusinessVertical.homeAppliances,
          defaultUnit: UnitType.piece,
          allowedUnits: [UnitType.piece, UnitType.box],
          supportWarranty: true,
          extraFields: [
            CustomFieldSchema(
              key: 'brand_model',
              label: 'الماركة والموديل',
              hint: 'مثال: LG Inverter 18000 BTU',
            ),
            CustomFieldSchema(
              key: 'power_spec',
              label: 'الاستطاعة / الفولت / السعة',
              hint: 'مثال: 220V - 2000W - 12 كغ',
            ),
            CustomFieldSchema(
              key: 'warranty_months',
              label: 'كفالة الشركة (بالأشهر)',
              hint: 'مثال: 24',
            ),
          ],
        );

      case BusinessVertical.supermarket:
        return const BusinessTemplate(
          vertical: BusinessVertical.supermarket,
          defaultUnit: UnitType.piece,
          allowedUnits: [
            UnitType.piece,
            UnitType.pack,
            UnitType.box,
            UnitType.kilogram,
            UnitType.gram,
            UnitType.liter,
          ],
          trackExpiryDate: true,
          supportScaleWeight: true,
          extraFields: [
            CustomFieldSchema(
              key: 'barcode',
              label: 'الباركود الدولي (EAN)',
              hint: 'امسح الباركود بالكاميرا',
            ),
            CustomFieldSchema(
              key: 'expiry_date',
              label: 'تاريخ انتهاء الصلاحية',
              hint: 'YYYY-MM-DD',
              isDate: true,
            ),
            CustomFieldSchema(
              key: 'pack_size',
              label: 'عدد القطع داخل الكرتونة',
              hint: 'مثال: 24',
            ),
          ],
        );

      case BusinessVertical.clothing:
        return const BusinessTemplate(
          vertical: BusinessVertical.clothing,
          defaultUnit: UnitType.piece,
          allowedUnits: [UnitType.piece, UnitType.pack],
          extraFields: [
            CustomFieldSchema(key: 'size', label: 'المقاس', hint: 'S, M, L, XL / 42'),
            CustomFieldSchema(key: 'color', label: 'اللون', hint: 'أبيض، كحلي...'),
            CustomFieldSchema(key: 'season', label: 'الموسم / الموديل', hint: 'صيفي / شتوي'),
          ],
        );

      case BusinessVertical.pharmacy:
        return const BusinessTemplate(
          vertical: BusinessVertical.pharmacy,
          defaultUnit: UnitType.box,
          allowedUnits: [UnitType.box, UnitType.pack, UnitType.piece],
          trackExpiryDate: true,
          extraFields: [
            CustomFieldSchema(key: 'active_ingredient', label: 'التركيب العلمي', hint: 'Paracetamol 500mg'),
            CustomFieldSchema(key: 'batch_no', label: 'رقم التشغيلة (Batch)', hint: 'B-2026'),
            CustomFieldSchema(key: 'expiry_date', label: 'تاريخ الانتهاء', hint: 'YYYY-MM-DD', isDate: true),
          ],
        );

      case BusinessVertical.hardware:
        return const BusinessTemplate(
          vertical: BusinessVertical.hardware,
          defaultUnit: UnitType.piece,
          allowedUnits: [UnitType.piece, UnitType.meter, UnitType.kilogram, UnitType.box],
          extraFields: [
            CustomFieldSchema(key: 'dimensions', label: 'القياس / القطر', hint: 'مثال: 1/2 إنش - 3 متر'),
            CustomFieldSchema(key: 'material', label: 'المادة / المنشأ', hint: 'نحاس، PVC، حديد'),
          ],
        );

      case BusinessVertical.general:
        return const BusinessTemplate(
          vertical: BusinessVertical.general,
          defaultUnit: UnitType.piece,
          allowedUnits: UnitType.values,
          extraFields: [
            CustomFieldSchema(key: 'category', label: 'التصنيف', hint: 'اختياري'),
            CustomFieldSchema(key: 'notes', label: 'ملاحظات الصنف', hint: 'اختياري'),
          ],
        );
    }
  }
}

/// نموذج الصنف الشامل (متوافق للخلف مع النسخة الحالية في تطبيق تيم)
class ProductItem {
  final String id;
  final String warehouseId;
  final String name;
  final String code;
  final String barcode;
  final UnitType unit;
  final double quantity;
  final double minStockAlert; // حد التنبيه للنواقص
  final double costPrice; // سعر الشراء (الكلفة) لحساب صافي الربح
  final double sellPrice; // سعر المبيع
  final String? imageUrl;
  final List<String> serialNumbers; // للأجهزة (IMEI / S/N)
  final Map<String, String> attributes; // الحقول الديناميكية حسب المهنة
  final DateTime updatedAt;

  ProductItem({
    required this.id,
    required this.warehouseId,
    required this.name,
    required this.code,
    this.barcode = '',
    this.unit = UnitType.piece,
    required this.quantity,
    this.minStockAlert = 3,
    this.costPrice = 0,
    required this.sellPrice,
    this.imageUrl,
    this.serialNumbers = const [],
    this.attributes = const {},
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  double get totalCostValue => quantity * costPrice;
  double get totalSellValue => quantity * sellPrice;
  double get unitProfit => sellPrice - costPrice;
  bool get isLowStock => quantity <= minStockAlert;

  ProductItem copyWith({
    String? id,
    String? warehouseId,
    String? name,
    String? code,
    String? barcode,
    UnitType? unit,
    double? quantity,
    double? minStockAlert,
    double? costPrice,
    double? sellPrice,
    String? imageUrl,
    List<String>? serialNumbers,
    Map<String, String>? attributes,
    DateTime? updatedAt,
  }) {
    return ProductItem(
      id: id ?? this.id,
      warehouseId: warehouseId ?? this.warehouseId,
      name: name ?? this.name,
      code: code ?? this.code,
      barcode: barcode ?? this.barcode,
      unit: unit ?? this.unit,
      quantity: quantity ?? this.quantity,
      minStockAlert: minStockAlert ?? this.minStockAlert,
      costPrice: costPrice ?? this.costPrice,
      sellPrice: sellPrice ?? this.sellPrice,
      imageUrl: imageUrl ?? this.imageUrl,
      serialNumbers: serialNumbers ?? this.serialNumbers,
      attributes: attributes ?? this.attributes,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'warehouseId': warehouseId,
      'name': name,
      'code': code,
      'barcode': barcode,
      'unit': unit.id,
      'qty': quantity, // توافق مع الحقل القديم
      'quantity': quantity,
      'minStockAlert': minStockAlert,
      'costPrice': costPrice,
      'price': sellPrice, // توافق مع الحقل القديم
      'sellPrice': sellPrice,
      'imageUrl': imageUrl,
      'serialNumbers': serialNumbers,
      'attributes': attributes,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory ProductItem.fromMap(Map<String, dynamic> map, {String defaultWarehouseId = 'main'}) {
    return ProductItem(
      id: (map['id'] ?? '').toString(),
      warehouseId: (map['warehouseId'] ?? defaultWarehouseId).toString(),
      name: (map['name'] ?? '').toString(),
      code: (map['code'] ?? '').toString(),
      barcode: (map['barcode'] ?? '').toString(),
      unit: UnitType.fromId(map['unit']?.toString()),
      quantity: ((map['quantity'] ?? map['qty'] ?? 0) as num).toDouble(),
      minStockAlert: ((map['minStockAlert'] ?? 3) as num).toDouble(),
      costPrice: ((map['costPrice'] ?? 0) as num).toDouble(),
      sellPrice: ((map['sellPrice'] ?? map['price'] ?? 0) as num).toDouble(),
      imageUrl: map['imageUrl']?.toString(),
      serialNumbers: List<String>.from(map['serialNumbers'] ?? const []),
      attributes: Map<String, String>.from(map['attributes'] ?? const {}),
      updatedAt: DateTime.tryParse(map['updatedAt']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

/// أنواع حركات المستودع (إدخال، إخراج مبيع، مرتجع، تحويل بين الفروع، تسوية جرد)
enum StockMovementType {
  stockIn('in', 'إدخال بضاعة (شراء)'),
  saleOut('sale', 'تخريج مبيع'),
  returnIn('return', 'مرتجع مبيعات'),
  transfer('transfer', 'تحويل بين المخازن'),
  auditAdjustment('audit', 'تسوية جرد');

  final String id;
  final String label;
  const StockMovementType(this.id, this.label);

  static StockMovementType fromId(String? id) {
    return StockMovementType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => StockMovementType.stockIn,
    );
  }
}

/// سجل حركة المستودع والجرد
class StockMovement {
  final String id;
  final String itemId;
  final String itemName;
  final String warehouseId;
  final String? targetWarehouseId;
  final StockMovementType type;
  final double quantityDelta; // موجب للإدخال وسالب للإخراج
  final double unitCost;
  final double unitPrice;
  final String? invoiceId;
  final String? serialNumber;
  final String note;
  final DateTime createdAt;

  const StockMovement({
    required this.id,
    required this.itemId,
    required this.itemName,
    required this.warehouseId,
    this.targetWarehouseId,
    required this.type,
    required this.quantityDelta,
    required this.unitCost,
    required this.unitPrice,
    this.invoiceId,
    this.serialNumber,
    this.note = '',
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'itemId': itemId,
        'itemName': itemName,
        'warehouseId': warehouseId,
        'targetWarehouseId': targetWarehouseId,
        'type': type.id,
        'quantityDelta': quantityDelta,
        'unitCost': unitCost,
        'unitPrice': unitPrice,
        'invoiceId': invoiceId,
        'serialNumber': serialNumber,
        'note': note,
        'createdAt': createdAt.toIso8601String(),
      };

  factory StockMovement.fromMap(Map<String, dynamic> map) => StockMovement(
        id: (map['id'] ?? '').toString(),
        itemId: (map['itemId'] ?? '').toString(),
        itemName: (map['itemName'] ?? '').toString(),
        warehouseId: (map['warehouseId'] ?? 'main').toString(),
        targetWarehouseId: map['targetWarehouseId']?.toString(),
        type: StockMovementType.fromId(map['type']?.toString()),
        quantityDelta: ((map['quantityDelta'] ?? 0) as num).toDouble(),
        unitCost: ((map['unitCost'] ?? 0) as num).toDouble(),
        unitPrice: ((map['unitPrice'] ?? 0) as num).toDouble(),
        invoiceId: map['invoiceId']?.toString(),
        serialNumber: map['serialNumber']?.toString(),
        note: (map['note'] ?? '').toString(),
        createdAt: DateTime.tryParse(map['createdAt']?.toString() ?? '') ?? DateTime.now(),
      );
}

/// سطر واحد داخل الفاتورة
class InvoiceLine {
  final String itemId;
  final String itemName;
  final String code;
  final UnitType unit;
  final double quantity;
  final double unitCost;
  final double unitPrice;
  final String? serialNumber; // IMEI / S/N للقطعة المباعة

  const InvoiceLine({
    required this.itemId,
    required this.itemName,
    required this.code,
    this.unit = UnitType.piece,
    required this.quantity,
    required this.unitCost,
    required this.unitPrice,
    this.serialNumber,
  });

  double get lineTotal => quantity * unitPrice;
  double get lineProfit => quantity * (unitPrice - unitCost);

  Map<String, dynamic> toMap() => {
        'itemId': itemId,
        'itemName': itemName,
        'code': code,
        'unit': unit.id,
        'quantity': quantity,
        'unitCost': unitCost,
        'unitPrice': unitPrice,
        'serialNumber': serialNumber,
      };

  factory InvoiceLine.fromMap(Map<String, dynamic> map) => InvoiceLine(
        itemId: (map['itemId'] ?? '').toString(),
        itemName: (map['itemName'] ?? '').toString(),
        code: (map['code'] ?? '').toString(),
        unit: UnitType.fromId(map['unit']?.toString()),
        quantity: ((map['quantity'] ?? 1) as num).toDouble(),
        unitCost: ((map['unitCost'] ?? 0) as num).toDouble(),
        unitPrice: ((map['unitPrice'] ?? 0) as num).toDouble(),
        serialNumber: map['serialNumber']?.toString(),
      );
}

enum InvoiceKind {
  sale('sale', 'فاتورة مبيع'),
  purchase('purchase', 'فاتورة شراء (إدخال مستودع)'),
  saleReturn('sale_return', 'مرتجع مبيعات'),
  quote('quote', 'عرض سعر');

  final String id;
  final String label;
  const InvoiceKind(this.id, this.label);

  static InvoiceKind fromId(String? id) {
    return InvoiceKind.values.firstWhere(
      (e) => e.id == id,
      orElse: () => InvoiceKind.sale,
    );
  }
}

enum PaymentMethod {
  cash('cash', 'نقدي'),
  credit('credit', 'آجل (ذمم)'),
  transfer('transfer', 'حوالة / شام كاش / بنك');

  final String id;
  final String label;
  const PaymentMethod(this.id, this.label);

  static PaymentMethod fromId(String? id) {
    return PaymentMethod.values.firstWhere(
      (e) => e.id == id,
      orElse: () => PaymentMethod.cash,
    );
  }
}

/// نموذج الفاتورة الكاملة الجاهزة للطباعة والمحاسبة
class InvoiceRecord {
  final String id;
  final int invoiceNumber;
  final String warehouseId;
  final String warehouseName;
  final InvoiceKind kind;
  final PaymentMethod paymentMethod;
  final String customerOrSupplierName;
  final String customerPhone;
  final String currencyLabel; // مثال: ل.س جديدة أو $
  final double exchangeRate; // سعر الصرف وقت الفاتورة
  final List<InvoiceLine> lines;
  final double discount;
  final double paidAmount;
  final String notes;
  final DateTime createdAt;

  const InvoiceRecord({
    required this.id,
    required this.invoiceNumber,
    required this.warehouseId,
    required this.warehouseName,
    this.kind = InvoiceKind.sale,
    this.paymentMethod = PaymentMethod.cash,
    this.customerOrSupplierName = 'زبون نقدي',
    this.customerPhone = '',
    this.currencyLabel = 'ل.س جديدة',
    this.exchangeRate = 1.0,
    required this.lines,
    this.discount = 0,
    required this.paidAmount,
    this.notes = '',
    required this.createdAt,
  });

  double get subtotal => lines.fold(0.0, (sum, l) => sum + l.lineTotal);
  double get grandTotal => (subtotal - discount).clamp(0.0, double.infinity);
  double get remainingDebt => (grandTotal - paidAmount).clamp(0.0, double.infinity);
  double get totalProfit => lines.fold(0.0, (sum, l) => sum + l.lineProfit) - discount;

  Map<String, dynamic> toMap() => {
        'id': id,
        'invoiceNumber': invoiceNumber,
        'warehouseId': warehouseId,
        'warehouseName': warehouseName,
        'kind': kind.id,
        'paymentMethod': paymentMethod.id,
        'customerOrSupplierName': customerOrSupplierName,
        'customerPhone': customerPhone,
        'currencyLabel': currencyLabel,
        'exchangeRate': exchangeRate,
        'lines': lines.map((e) => e.toMap()).toList(),
        'discount': discount,
        'paidAmount': paidAmount,
        'notes': notes,
        'createdAt': createdAt.toIso8601String(),
      };

  factory InvoiceRecord.fromMap(Map<String, dynamic> map) => InvoiceRecord(
        id: (map['id'] ?? '').toString(),
        invoiceNumber: ((map['invoiceNumber'] ?? 1) as num).toInt(),
        warehouseId: (map['warehouseId'] ?? 'main').toString(),
        warehouseName: (map['warehouseName'] ?? 'المخزن الرئيسي').toString(),
        kind: InvoiceKind.fromId(map['kind']?.toString()),
        paymentMethod: PaymentMethod.fromId(map['paymentMethod']?.toString()),
        customerOrSupplierName: (map['customerOrSupplierName'] ?? 'زبون نقدي').toString(),
        customerPhone: (map['customerPhone'] ?? '').toString(),
        currencyLabel: (map['currencyLabel'] ?? 'ل.س جديدة').toString(),
        exchangeRate: ((map['exchangeRate'] ?? 1.0) as num).toDouble(),
        lines: (map['lines'] as List<dynamic>? ?? [])
            .map((e) => InvoiceLine.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
        discount: ((map['discount'] ?? 0) as num).toDouble(),
        paidAmount: ((map['paidAmount'] ?? 0) as num).toDouble(),
        notes: (map['notes'] ?? '').toString(),
        createdAt: DateTime.tryParse(map['createdAt']?.toString() ?? '') ?? DateTime.now(),
      );

  String toJson() => jsonEncode(toMap());
}

/// نموذج المخزن / الفرع مع ربطه بقالب المهنة
class WarehouseProfile {
  final String id;
  final String name;
  final String branchName;
  final BusinessVertical vertical;
  final String phone;
  final String address;
  final String invoiceFooterNote;

  const WarehouseProfile({
    required this.id,
    required this.name,
    required this.branchName,
    this.vertical = BusinessVertical.general,
    this.phone = '',
    this.address = '',
    this.invoiceFooterNote = 'شكراً لتعاملكم معنا',
  });

  BusinessTemplate get template => BusinessTemplate.forVertical(vertical);

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'branchName': branchName,
        'vertical': vertical.id,
        'phone': phone,
        'address': address,
        'invoiceFooterNote': invoiceFooterNote,
      };

  factory WarehouseProfile.fromMap(Map<String, dynamic> map) => WarehouseProfile(
        id: (map['id'] ?? 'main').toString(),
        name: (map['name'] ?? 'المخزن الرئيسي').toString(),
        branchName: (map['branchName'] ?? 'الفرع الرئيسي').toString(),
        vertical: BusinessVertical.fromId(map['vertical']?.toString()),
        phone: (map['phone'] ?? '').toString(),
        address: (map['address'] ?? '').toString(),
        invoiceFooterNote: (map['invoiceFooterNote'] ?? 'شكراً لتعاملكم معنا').toString(),
      );
}

/// محرك الحسابات والتقارير (يومي / أسبوعي / شهري + جرد + ذمم)
class StoreAnalyticsEngine {
  static Map<String, double> summarizePeriod({
    required List<InvoiceRecord> invoices,
    required DateTime from,
    required DateTime to,
    String? warehouseId,
  }) {
    double salesTotal = 0;
    double purchasesTotal = 0;
    double returnsTotal = 0;
    double netProfit = 0;
    double cashCollected = 0;
    double openReceivables = 0;

    for (final inv in invoices) {
      if (warehouseId != null && inv.warehouseId != warehouseId) continue;
      if (inv.createdAt.isBefore(from) || inv.createdAt.isAfter(to)) continue;

      switch (inv.kind) {
        case InvoiceKind.sale:
          salesTotal += inv.grandTotal;
          netProfit += inv.totalProfit;
          cashCollected += inv.paidAmount;
          openReceivables += inv.remainingDebt;
          break;
        case InvoiceKind.purchase:
          purchasesTotal += inv.grandTotal;
          break;
        case InvoiceKind.saleReturn:
          returnsTotal += inv.grandTotal;
          netProfit -= inv.totalProfit;
          break;
        case InvoiceKind.quote:
          break;
      }
    }

    return {
      'salesTotal': salesTotal,
      'purchasesTotal': purchasesTotal,
      'returnsTotal': returnsTotal,
      'netProfit': netProfit,
      'cashCollected': cashCollected,
      'openReceivables': openReceivables,
    };
  }

  static Map<String, double> todaySummary(List<InvoiceRecord> invoices, {String? warehouseId}) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = start.add(const Duration(days: 1)).subtract(const Duration(milliseconds: 1));
    return summarizePeriod(invoices: invoices, from: start, to: end, warehouseId: warehouseId);
  }

  static Map<String, double> last7DaysSummary(List<InvoiceRecord> invoices, {String? warehouseId}) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
    return summarizePeriod(invoices: invoices, from: start, to: now, warehouseId: warehouseId);
  }

  static Map<String, double> thisMonthSummary(List<InvoiceRecord> invoices, {String? warehouseId}) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    return summarizePeriod(invoices: invoices, from: start, to: now, warehouseId: warehouseId);
  }
}
