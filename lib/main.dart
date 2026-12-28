import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const TeamApp());
}

class TeamApp extends StatelessWidget {
  const TeamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'تيم',
      locale: const Locale('ar', 'SY'),
      supportedLocales: const [Locale('ar', 'SY')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1B5E20),
        scaffoldBackgroundColor: const Color(0xFFF4F6F8),
      ),
      home: const TeamHomeScreen(),
    );
  }
}

class ProductItem {
  String code;
  String name;
  int qty;
  double priceNewSyp;
  String? imagePath;

  ProductItem({
    required this.code,
    required this.name,
    required this.qty,
    required this.priceNewSyp,
    this.imagePath,
  });

  double get totalNewSyp => qty * priceNewSyp;
}

class SaleEntry {
  final String warehouseId;
  final String itemCode;
  final String itemName;
  final int qtySold;
  final double unitPriceNewSyp;
  final DateTime timestamp;
  final String? proofImagePath;

  SaleEntry({
    required this.warehouseId,
    required this.itemCode,
    required this.itemName,
    required this.qtySold,
    required this.unitPriceNewSyp,
    required this.timestamp,
    this.proofImagePath,
  });

  double get totalNewSyp => qtySold * unitPriceNewSyp;
}

class WarehouseStore {
  final String id;
  String name;
  String branch;
  final List<ProductItem> items;

  WarehouseStore({
    required this.id,
    required this.name,
    required this.branch,
    required this.items,
  });
}

class TeamHomeScreen extends StatefulWidget {
  const TeamHomeScreen({super.key});

  @override
  State<TeamHomeScreen> createState() => _TeamHomeScreenState();
}

class _TeamHomeScreenState extends State<TeamHomeScreen> {
  bool showInNewSyp = true;
  double usdToNewSypRate = 124.0;
  String rateSource = 'بانتظار sp-today.com';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  String merchantName = 'الفرع الرئيسي';
  String branchName = 'دمشق - المركز';
  String? googleAccountEmail;
  bool isMasterDevice = true;
  String syncStatus = 'محلي (بانتظار ربط Firebase لحساب غوغل)';

  final List<WarehouseStore> warehouses = [
    WarehouseStore(
      id: 'w1',
      name: 'المخزن الرئيسي',
      branch: 'الفرع الرئيسي',
      items: [
        ProductItem(
          code: '23266',
          name: 'وصلات',
          qty: 50,
          priceNewSyp: 715.0,
        ),
      ],
    ),
  ];
  int activeWarehouseIndex = 0;

  final List<SaleEntry> sales = [];

  WarehouseStore get currentWarehouse => warehouses[activeWarehouseIndex];

  @override
  void initState() {
    super.initState();
    _fetchExchangeRateFromSpTodayOnly();
    _rateTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _fetchExchangeRateFromSpTodayOnly(),
    );
  }

  @override
  void dispose() {
    _rateTimer?.cancel();
    super.dispose();
  }

  String _formatLastUpdate() {
    final dt = lastRateUpdatedAt;
    if (dt == null) return 'لم يُحدّث بعد';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _fetchExchangeRateFromSpTodayOnly() async {
    setState(() => isLoadingRate = true);
    try {
      final res = await http
          .get(
            Uri.parse('https://sp-today.com/'),
            headers: {
              'User-Agent': 'Mozilla/5.0 (Android 14; Mobile)',
              'Accept': 'text/html,application/xhtml+xml',
            },
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final cleanText = res.body
            .replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll('&nbsp;', ' ')
            .replaceAll(',', '');

        final usdMatch = RegExp(
          r'(?:USD|دولار)[^\d]{0,40}(\d+(?:\.\d{1,2})?)',
          caseSensitive: false,
        ).firstMatch(cleanText);

        final parsed = double.tryParse(usdMatch?.group(1) ?? '');
        if (parsed != null && parsed > 0 && mounted) {
          setState(() {
            usdToNewSypRate = parsed;
            rateSource = 'sp-today.com';
            lastRateUpdatedAt = DateTime.now();
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => rateSource = 'تعذر الوصول لـ sp-today.com');
      }
    } finally {
      if (mounted) setState(() => isLoadingRate = false);
    }
  }

  String formatMoney(double newSypAmount) {
    if (showInNewSyp) {
      return '${newSypAmount.toStringAsFixed(1)} ل.س جديدة';
    }
    final usd = usdToNewSypRate > 0 ? newSypAmount / usdToNewSypRate : 0.0;
    return r'$' + usd.toStringAsFixed(2);
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  double get dailySalesNewSyp {
    final now = DateTime.now();
    return sales
        .where((s) =>
            s.warehouseId == currentWarehouse.id && _isSameDay(s.timestamp, now))
        .fold(0.0, (sum, s) => sum + s.totalNewSyp);
  }

  double get weeklySalesNewSyp {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    return sales
        .where((s) =>
            s.warehouseId == currentWarehouse.id && s.timestamp.isAfter(cutoff))
        .fold(0.0, (sum, s) => sum + s.totalNewSyp);
  }

  void _showCameraSetupNotice(String actionLabel) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'لتفعيل الكاميرا في ($actionLabel): أضف image_picker في pubspec.yaml وصلاحية CAMERA في AndroidManifest.xml.',
        ),
      ),
    );
  }

  void _addWarehouseDialog() {
    final nameCtrl = TextEditingController();
    final branchCtrl = TextEditingController(text: branchName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة مخزن / متجر جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم المخزن أو المتجر',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: branchCtrl,
              decoration: const InputDecoration(
                labelText: 'الفرع',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              setState(() {
                warehouses.add(
                  WarehouseStore(
                    id: 'w_${DateTime.now().millisecondsSinceEpoch}',
                    name: nameCtrl.text.trim(),
                    branch: branchCtrl.text.trim().isEmpty
                        ? branchName
                        : branchCtrl.text.trim(),
                    items: [],
                  ),
                );
                activeWarehouseIndex = warehouses.length - 1;
              });
              Navigator.pop(ctx);
            },
            child: const Text('حفظ المخزن'),
          ),
        ],
      ),
    );
  }

  void _addOrRestockDialog({ProductItem? existing}) {
    final isRestock = existing != null;
    final codeCtrl = TextEditingController(
      text: existing?.code ?? '${23266 + currentWarehouse.items.length}',
    );
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final qtyCtrl = TextEditingController(text: isRestock ? '10' : '50');
    final priceCtrl = TextEditingController(
      text: existing != null ? existing.priceNewSyp.toStringAsFixed(1) : '',
    );
    String? pickedImagePath = existing?.imagePath;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            left: 16,
            right: 16,
            top: 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isRestock ? 'إضافة كمية (زيادة المخزون)' : 'إضافة صنف جديد',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () {
                  _showCameraSetupNotice('إضافة صورة القطعة');
                  setModalState(() => pickedImagePath = null);
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(
                  pickedImagePath == null
                      ? 'تصوير / اختيار صورة القطعة'
                      : 'تم إرفاق صورة',
                ),
              ),
              const SizedBox(height: 10),
              if (!isRestock)
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف (مثلاً وصلات)',
                    border: OutlineInputBorder(),
                  ),
                ),
              if (!isRestock) const SizedBox(height: 10),
              Row(
                children: [
                  if (!isRestock)
                    Expanded(
                      child: TextField(
                        controller: codeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'الكود',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  if (!isRestock) const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: isRestock ? 'الكمية المضافة (+)' : 'العدد',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'السعر (ل.س جديدة)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () {
                  final qty = int.tryParse(qtyCtrl.text) ?? 0;
                  final price = double.tryParse(priceCtrl.text) ?? 0;
                  if (qty <= 0) return;

                  setState(() {
                    if (isRestock) {
                      existing.qty += qty;
                      if (price > 0) existing.priceNewSyp = price;
                      if (pickedImagePath != null) {
                        existing.imagePath = pickedImagePath;
                      }
                    } else {
                      if (nameCtrl.text.trim().isEmpty || price <= 0) return;
                      currentWarehouse.items.add(
                        ProductItem(
                          code: codeCtrl.text.trim(),
                          name: nameCtrl.text.trim(),
                          qty: qty,
                          priceNewSyp: price,
                          imagePath: pickedImagePath,
                        ),
                      );
                    }
                  });
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.check),
                label: Text(isRestock ? 'تأكيد الزيادة' : 'إضافة للمخزون'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _sellDialog(ProductItem item) {
    final qtyCtrl = TextEditingController(text: '1');
    String? saleProofPath;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('بيع: ${item.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('المتوفر في ${currentWarehouse.name}:${item.qty}'),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'الكمية المباعة (-)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () {
                  _showCameraSetupNotice('تصوير عند البيع');
                  setDialogState(() => saleProofPath = null);
                },
                icon: const Icon(Icons.photo_camera),
                label: const Text('كاميرا البيع (اختياري)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final sold = int.tryParse(qtyCtrl.text) ?? 0;
                if (sold <= 0 || sold > item.qty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('الكمية غير صالحة أو أكبر من المتوفر'),
                    ),
                  );
                  return;
                }
                setState(() {
                  item.qty -= sold;
                  sales.insert(
                    0,
                    SaleEntry(
                      warehouseId: currentWarehouse.id,
                      itemCode: item.code,
                      itemName: item.name,
                      qtySold: sold,
                      unitPriceNewSyp: item.priceNewSyp,
                      timestamp: DateTime.now(),
                      proofImagePath: saleProofPath,
                    ),
                  );
                });
                Navigator.pop(ctx);
              },
              child: const Text('تأكيد البيع'),
            ),
          ],
        ),
      ),
    );
  }

  void _editRateDialog() {
    final ctrl = TextEditingController(text: usdToNewSypRate.toString());
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('سعر الصرف (للمقارنة مع الدولار)'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: '1 دولار = كم ل.س جديدة',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(ctrl.text);
              if (v != null && v > 0) {
                setState(() {
                  usdToNewSypRate = v;
                  rateSource = 'يدوي';
                  lastRateUpdatedAt = DateTime.now();
                });
              }
              Navigator.pop(ctx);
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final subtotalNewSyp = currentWarehouse.items
        .fold(0.0, (sum, item) => sum + item.totalNewSyp);

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text('تيم • ${currentWarehouse.name}'),
          backgroundColor: const Color(0xFF1B5E20),
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip: 'تبديل العملة (ل.س جديدة / دولار)',
              onPressed: () => setState(() => showInNewSyp = !showInNewSyp),
              icon: Icon(
                  showInNewSyp ? Icons.currency_exchange : Icons.attach_money),
            ),
            IconButton(
              tooltip: 'تحديث السعر من sp-today.com',
              onPressed:
                  isLoadingRate ? null : _fetchExchangeRateFromSpTodayOnly,
              icon: isLoadingRate
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.sync),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            
