import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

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
  final ImagePicker _picker = ImagePicker();

  bool showInNewSyp = true;
  double usdToNewSypRate = 142.0;
  String rateSource = 'افتراضي (142.0)';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  late final TextEditingController _merchantCtrl;
  late final TextEditingController _branchCtrl;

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
          code: '1',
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
    _merchantCtrl = TextEditingController(text: 'الفرع الرئيسي');
    _branchCtrl = TextEditingController(text: 'دمشق - المركز');
    _fetchExchangeRateFromSpTodayOnly();
    _rateTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _fetchExchangeRateFromSpTodayOnly(),
    );
  }

  @override
  void dispose() {
    _rateTimer?.cancel();
    _merchantCtrl.dispose();
    _branchCtrl.dispose();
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

  Future<String?> _captureOrPickImage(BuildContext ctx) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: ctx,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('تصوير بالكاميرا'),
              onTap: () => Navigator.pop(sheetCtx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('اختيار من المعرض'),
              onTap: () => Navigator.pop(sheetCtx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return null;
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        imageQuality: 75,
      );
      return file?.path;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر فتح الكاميرا: $e')),
        );
      }
      return null;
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

  void _addWarehouseDialog() {
    final nameCtrl = TextEditingController();
    final branchCtrl = TextEditingController(text: _branchCtrl.text);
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
                        ? _branchCtrl.text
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

  void _editItemDialog(ProductItem item) {
    final nameCtrl = TextEditingController(text: item.name);
    final codeCtrl = TextEditingController(text: item.code);
    final qtyCtrl = TextEditingController(text: item.qty.toString());
    final priceCtrl =
        TextEditingController(text: item.priceNewSyp.toStringAsFixed(1));
    String? pickedImagePath = item.imagePath;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('تعديل: ${item.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await _captureOrPickImage(ctx);
                    if (path != null) {
                      setDialogState(() => pickedImagePath = path);
                    }
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    pickedImagePath == null
                        ? 'إرفاق / تصوير صورة'
                        : 'تغيير الصورة',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'الكود',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: qtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'الكمية المتوفرة',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: priceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'سعر القطعة (ل.س جديدة)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                final code = codeCtrl.text.trim();
                final qty = int.tryParse(qtyCtrl.text.trim());
                final price = double.tryParse(priceCtrl.text.trim());
                if (name.isEmpty || qty == null || qty < 0 || price == null || price < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('يرجى إدخال بيانات صحيحة')),
                  );
                  return;
                }
                setState(() {
                  item.name = name;
                  item.code = code.isEmpty ? item.code : code;
                  item.qty = qty;
                  item.priceNewSyp = price;
                  item.imagePath = pickedImagePath;
                });
                Navigator.pop(ctx);
              },
              child: const Text('حفظ التعديل'),
            ),
          ],
        ),
      ),
    );
  }

  void _deleteItemDialog(int index) {
    final item = currentWarehouse.items[index];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: Text('هل تريد حذف الصنف "${item.name}" من المخزن؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              setState(() {
                currentWarehouse.items.removeAt(index);
              });
              Navigator.pop(ctx);
            },
            child: const Text('حذف'),
          ),
        ],
      ),
    );
  }

  void _addOrRestockDialog({ProductItem? existing}) {
    final isRestock = existing != null;
    final nextCode = '${currentWarehouse.items.length + 1}';
    final codeCtrl = TextEditingController(text: existing?.code ?? nextCode);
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
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) {
                    setModalState(() => pickedImagePath = path);
                  }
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
                          code: codeCtrl.text.trim().isEmpty
                              ? nextCode
                              : codeCtrl.text.trim(),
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
              Text('المتوفر في ${currentWarehouse.name}: ${item.qty}'),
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
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) {
                    setDialogState(() => saleProofPath = path);
                  }
                },
                icon: const Icon(Icons.photo_camera),
                label: Text(
                  saleProofPath == null
                      ? 'كاميرا البيع (اختياري)'
                      : 'تم إرفاق صورة البيع',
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
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.amber,
            tabs: [
              Tab(text: 'المخزون والبيع'),
              Tab(text: 'المبيعات'),
              Tab(text: 'المخازن والفرع'),
              Tab(text: 'حساب غوغل'),
            ],
          ),
        ),
        body: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: Colors.amber.shade100,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _editRateDialog,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'العملة: ${showInNewSyp ? "ل.س جديدة" : "دولار"} | \$1 = ${usdToNewSypRate.toStringAsFixed(1)} ($rateSource)',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            'آخر تحديث: ${_formatLastUpdate()}',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey.shade800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ChoiceChip(
                    label: Text(
                      showInNewSyp ? 'ل.س جديدة' : 'USD',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: true,
                    onSelected: (_) =>
                        setState(() => showInNewSyp = !showInNewSyp),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                    itemCount: currentWarehouse.items.length,
                    itemBuilder: (ctx, i) {
                      final item = currentWarehouse.items[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (item.imagePath != null &&
                                      File(item.imagePath!).existsSync())
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.file(
                                        File(item.imagePath!),
                                        width: 52,
                                        height: 52,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  else
                                    const CircleAvatar(
                                      child: Icon(Icons.inventory_2),
                                    ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.name,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Text(
                                            'كود: ${item.code} • المتوفر: ${item.qty}'),
                                      ],
                                    ),
                                  ),
                                  PopupMenuButton<String>(
                                    tooltip: 'خيارات الصنف',
                                    onSelected: (value) {
                                      if (value == 'edit') {
                                        _editItemDialog(item);
                                      } else if (value == 'delete') {
                                        _deleteItemDialog(i);
                                      }
                                    },
                                    itemBuilder: (context) => const [
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Row(
                                          children: [
                                            Icon(Icons.edit_outlined, size: 18),
                                            SizedBox(width: 8),
                                            Text('تعديل'),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Row(
                                          children: [
                                            Icon(Icons.delete_outline,
                                                size: 18, color: Colors.red),
                                            SizedBox(width: 8),
                                            Text('حذف',
                                                style: TextStyle(
                                                    color: Colors.red)),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const Divider(),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'القطعة : ${formatMoney(item.priceNewSyp)}',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.grey.shade700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'الإجمالي : ${formatMoney(item.totalNewSyp)}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF1B5E20),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Row(
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            _addOrRestockDialog(existing: item),
                                        icon: const Icon(Icons.add, size: 16),
                                        label: const Text('زيادة'),
                                      ),
                                      const SizedBox(width: 6),
                                      FilledButton.icon(
                                        onPressed: item.qty > 0
                                            ? () => _sellDialog(item)
                                            : null,
                                        icon: const Icon(Icons.point_of_sale,
                                            size: 16),
                                        label: const Text('مبيع'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Card(
                              color: Colors.green.shade50,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('مبيعات اليوم',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 6),
                                    Text(formatMoney(dailySalesNewSyp),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF1B5E20))),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Card(
                              color: Colors.blue.shade50,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('مبيعات الأسبوع',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 6),
                                    Text(formatMoney(weeklySalesNewSyp),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: Colors.blueGrey)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...sales
                          .where((s) => s.warehouseId == currentWarehouse.id)
                          .map(
                            (s) => Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                title: Text(
                                    '${s.itemName} (الكمية: ${s.qtySold})'),
                                subtitle: Text('كود: ${s.itemCode}'),
                                trailing: Text(
                                  formatMoney(s.totalNewSyp),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF1B5E20),
                                  ),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextField(
                        controller: _merchantCtrl,
                        decoration: const InputDecoration(
                          labelText: 'الاسم / التاجر',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _branchCtrl,
                        decoration: const InputDecoration(
                          labelText: 'الفرع',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: _addWarehouseDialog,
                        icon: const Icon(Icons.add_business),
                        label: const Text('إضافة مخزن / متجر جديد'),
                      ),
                      const SizedBox(height: 12),
                      ...List.generate(warehouses.length, (i) {
                        final w = warehouses[i];
                        final selected = i == activeWarehouseIndex;
                        return Card(
                          color: selected ? Colors.green.shade50 : null,
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(
                              selected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              color: selected
                                  ? const Color(0xFF1B5E20)
                                  : Colors.grey,
                            ),
                            title: Text(w.name),
                            subtitle: Text(
                              'الفرع: ${w.branch} • أصناف: ${w.items.length}',
                            ),
                            onTap: () =>
                                setState(() => activeWarehouseIndex = i),
                          ),
                        );
                      }),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.account_circle),
                          title:
                              Text(googleAccountEmail ?? 'لم يتم ربط حساب غوغل'),
                          subtitle: Text(syncStatus),
                          trailing: FilledButton(
                            onPressed: () {
                              setState(() {
                                googleAccountEmail = googleAccountEmail == null
                                    ? 'owner@gmail.com'
                                    : null;
                                syncStatus = googleAccountEmail == null
                                    ? 'تم فصل الحساب'
                                    : 'جاهز للمزامنة مع مشروع Firebase';
                              });
                            },
                            child: Text(
                              googleAccountEmail == null ? 'ربط غوغل' : 'فصل',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        title: const Text('هذا الجهاز هو الهاتف الأم (الأساسي)'),
                        subtitle: const Text(
                          'تعديلات الهاتف الأم تُعتمد وتُفرض على بقية الهواتف المرتبطة بالحساب',
                        ),
                        value: isMasterDevice,
                        onChanged: (v) => setState(() => isMasterDevice = v),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.all(14),
              color: Colors.white,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'قيمة المخزون الحالي',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  Text(
                    formatMoney(subtotalNewSyp),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: Color(0xFF1B5E20),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _addOrRestockDialog(),
          icon: const Icon(Icons.add),
          label: const Text('إضافة صنف'),
        ),
      ),
    );
  }
}
