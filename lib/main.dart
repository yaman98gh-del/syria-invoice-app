import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const InvoiceApp());
}

class InvoiceApp extends StatelessWidget {
  const InvoiceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'نظام المشتريات والفواتير',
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
      home: const PurchaseOrderScreen(),
    );
  }
}

class InvoiceItem {
  String code;
  String name;
  int qty;
  double priceUsd;

  InvoiceItem({
    required this.code,
    required this.name,
    required this.qty,
    required this.priceUsd,
  });

  double get totalUsd => qty * priceUsd;
}

class SaleRecord {
  final String itemCode;
  final String itemName;
  final int qtySold;
  final double unitPriceUsd;
  final DateTime timestamp;

  SaleRecord({
    required this.itemCode,
    required this.itemName,
    required this.qtySold,
    required this.unitPriceUsd,
    required this.timestamp,
  });

  double get totalUsd => qtySold * unitPriceUsd;
}

class PurchaseOrderScreen extends StatefulWidget {
  const PurchaseOrderScreen({super.key});

  @override
  State<PurchaseOrderScreen> createState() => _PurchaseOrderScreenState();
}

class _PurchaseOrderScreenState extends State<PurchaseOrderScreen> {
  double exchangeRate = 121.3; // سعر الصرف الافتراضي (ل.س جديدة لكل 1$)
  bool isNewSyp = true; // الليرة السورية الجديدة هي الأساسية
  bool isLoadingRate = false;
  double discountUsd = 0.0;
  double paidUsd = 0.0;

  final List<InvoiceItem> items = [
    InvoiceItem(
      code: '23266',
      name: 'وصلات',
      qty: 50,
      priceUsd: 5.0,
    ),
  ];

  final List<SaleRecord> sales = [];

  @override
  void initState() {
    super.initState();
    _fetchLiveOfficialRate();
  }

  Future<void> _fetchLiveOfficialRate() async {
    setState(() => isLoadingRate = true);
    try {
      final res = await http
          .get(Uri.parse('https://open.er-api.com/v6/latest/USD'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final sypRate = data['rates']?['SYP'];
        if (sypRate != null) {
          setState(() {
            final parsed = (sypRate as num).toDouble();
            exchangeRate = parsed > 1000 ? parsed / 100 : parsed;
          });
        }
      }
    } catch (_) {
      // الإبقاء على السعر الحالي عند غياب الاتصال
    } finally {
      if (mounted) setState(() => isLoadingRate = false);
    }
  }

  double get subtotalUsd =>
      items.fold(0.0, (sum, item) => sum + item.totalUsd);
  double get netTotalUsd =>
      (subtotalUsd - discountUsd).clamp(0.0, double.infinity);
  double get remainingUsd =>
      (netTotalUsd - paidUsd).clamp(0.0, double.infinity);

  double usdToSyp(double usdAmount) {
    final multiplier = isNewSyp ? exchangeRate : exchangeRate * 100;
    return usdAmount * multiplier;
  }

  String formatSyp(double usdAmount) {
    final val = usdToSyp(usdAmount);
    return '${val.toStringAsFixed(isNewSyp ? 1 : 0)} ${isNewSyp ? "ل.س جديدة" : "ل.س قديمة"}';
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  double get dailySalesUsd {
    final now = DateTime.now();
    return sales
        .where((s) => _isSameDay(s.timestamp, now))
        .fold(0.0, (sum, s) => sum + s.totalUsd);
  }

  double get weeklySalesUsd {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    return sales
        .where((s) => s.timestamp.isAfter(cutoff))
        .fold(0.0, (sum, s) => sum + s.totalUsd);
  }

  void _editExchangeRateDialog() {
    final controller = TextEditingController(text: exchangeRate.toString());
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تحديث سعر صرف الدولار'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'سعر 1 دولار بالليرة الجديدة (مثلاً 121.3)',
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
              final val = double.tryParse(controller.text);
              if (val != null && val > 0) {
                setState(() => exchangeRate = val);
              }
              Navigator.pop(ctx);
            },
            child: const Text('تحديث فوري'),
          ),
        ],
      ),
    );
  }

  void _sellItemDialog(int index) {
    final item = items[index];
    final qtyCtrl = TextEditingController(text: '1');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('بيع: ${item.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('المتوفر حالياً: ${item.qty}'),
            const SizedBox(height: 10),
            TextField(
              controller: qtyCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'الكمية المباعة (تخصم من المخزون)',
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
              final sold = int.tryParse(qtyCtrl.text) ?? 0;
              if (sold <= 0 || sold > item.qty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('الكمية غير صالحة أو أكبر من المتوفر')),
                );
                return;
              }
              setState(() {
                item.qty -= sold;
                sales.insert(
                  0,
                  SaleRecord(
                    itemCode: item.code,
                    itemName: item.name,
                    qtySold: sold,
                    unitPriceUsd: item.priceUsd,
                    timestamp: DateTime.now(),
                  ),
                );
              });
              Navigator.pop(ctx);
            },
            child: const Text('تأكيد البيع'),
          ),
        ],
      ),
    );
  }

  void _addItemDialog() {
    final codeCtrl = TextEditingController(text: '${23266 + items.length}');
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '50');
    final priceCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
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
            const Text('إضافة صنف جديد',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                  labelText: 'اسم الصنف (مثلاً وصلات)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                        labelText: 'الكود', border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'الكمية', border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: priceCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: r'السعر ($)', border: OutlineInputBorder()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                final price = double.tryParse(priceCtrl.text) ?? 0;
                final qty = int.tryParse(qtyCtrl.text) ?? 1;
                if (nameCtrl.text.isNotEmpty && price > 0 && qty > 0) {
                  setState(() {
                    items.add(InvoiceItem(
                      code: codeCtrl.text,
                      name: nameCtrl.text,
                      qty: qty,
                      priceUsd: price,
                    ));
                  });
                  Navigator.pop(ctx);
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('إضافة للفاتورة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('طلبية مشتريات #1'),
          backgroundColor: const Color(0xFF1B5E20),
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip: 'تحديث السعر من الإنترنت',
              onPressed: isLoadingRate ? null : _fetchLiveOfficialRate,
              icon: isLoadingRate
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.sync),
            ),
            IconButton(
              tooltip: 'تعديل سعر الصرف يدوياً',
              onPressed: _editExchangeRateDialog,
              icon: const Icon(Icons.currency_exchange),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.amber,
            tabs: [
              Tab(text: 'الفاتورة والأصناف'),
              Tab(text: 'المبيعات'),
              Tab(text: 'المدفوعات'),
              Tab(text: 'بيانات الفرع'),
            ],
          ),
        ),
        body: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: Colors.amber.shade100,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _editExchangeRateDialog,
                      child: Row(
                        children: [
                          const Icon(Icons.trending_up,
                              size: 18, color: Colors.black87),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'العملة الأساسية: ل.س | 1\$ = ${exchangeRate.toStringAsFixed(1)} ل.س جديدة',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ChoiceChip(
                    label: Text(isNewSyp ? 'ليرة جديدة' : 'ليرة قديمة',
                        style: const TextStyle(fontSize: 11)),
                    selected: isNewSyp,
                    onSelected: (val) => setState(() => isNewSyp = val),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  // 1. الأصناف والمخزون + زر مبيع
                  ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    itemBuilder: (ctx, i) {
                      final item = items[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Chip(
                                    label: Text('كود: ${item.code}'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  Row(
                                    children: [
                                      FilledButton.tonalIcon(
                                        onPressed: item.qty > 0
                                            ? () => _sellItemDialog(i)
                                            : null,
                                        icon: const Icon(Icons.point_of_sale,
                                            size: 18),
                                        label: const Text('مبيع'),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            color: Colors.red),
                                        onPressed: () =>
                                            setState(() => items.removeAt(i)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              Text(item.name,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold)),
                              const Divider(),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('المتوفر: ${item.qty}'),
                                  Text(formatSyp(item.priceUsd)),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        formatSyp(item.totalUsd),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF1B5E20),
                                            fontSize: 15),
                                      ),
                                      Text(
                                        '${item.totalUsd.toStringAsFixed(2)} \$',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.grey.shade700),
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
                  // 2. قائمة المبيعات اليومية والأسبوعية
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
                                    Text(formatSyp(dailySalesUsd),
                                        style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF1B5E20))),
                                    Text(
                                        '${dailySalesUsd.toStringAsFixed(2)} \$',
                                        style: const TextStyle(fontSize: 12)),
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
                                    Text(formatSyp(weeklySalesUsd),
                                        style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.blueGrey)),
                                    Text(
                                        '${weeklySalesUsd.toStringAsFixed(2)} \$',
                                        style: const TextStyle(fontSize: 12)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (sales.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text('لا توجد مبيعات مسجلة بعد. اضغط «مبيع» على أي صنف.'),
                          ),
                        )
                      else
                        ...sales.map((s) {
                          final dt = s.timestamp;
                          final dateStr =
                              '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              title: Text('${s.itemName} (الكمية: ${s.qtySold})'),
                              subtitle: Text('كود: ${s.itemCode} • $dateStr'),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(formatSyp(s.totalUsd),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF1B5E20))),
                                  Text('${s.totalUsd.toStringAsFixed(2)} \$',
                                      style: const TextStyle(fontSize: 11)),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                  // 3. المدفوعات والخصم
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        TextField(
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: r'قيمة الخصم بالدولار ($)',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => setState(
                              () => discountUsd = double.tryParse(v) ?? 0),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: r'المبلغ المدفوع بالدولار ($)',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) =>
                              setState(() => paidUsd = double.tryParse(v) ?? 0),
                        ),
                      ],
                    ),
                  ),
                  // 4. بيانات الفرع
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: const [
                      ListTile(
                        leading: Icon(Icons.description),
                        title: Text('الاسم'),
                        subtitle: Text('طلبية شراء عاجلة التنفيذ'),
                      ),
                      ListTile(
                        leading: Icon(Icons.store),
                        title: Text('الفرع / المخزن'),
                        subtitle: Text('الفرع الرئيسي - المخزن الرئيسي'),
                      ),
                      ListTile(
                        leading: Icon(Icons.calendar_today),
                        title: Text('تاريخ الاستحقاق'),
                        subtitle: Text('2026-12-30'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // الملخص المالي السفلي بالليرة السورية أولاً
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 8,
                      offset: const Offset(0, -2))
                ],
              ),
              child: Column(
                children: [
                  _summaryRow('الإجمالي الصافي', netTotalUsd, isBold: true),
                  const SizedBox(height: 4),
                  _summaryRow('المتبقي', remainingUsd,
                      color: Colors.red.shade700),
                ],
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addItemDialog,
          icon: const Icon(Icons.add),
          label: const Text('إضافة صنف'),
        ),
      ),
    );
  }

  Widget _summaryRow(String label, double usd,
      {bool isBold = false, Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: TextStyle(
                fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
                fontSize: 15)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              formatSyp(usd),
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: color ?? const Color(0xFF1B5E20)),
            ),
            Text(
              '${usd.toStringAsFixed(2)} \$',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700),
            ),
          ],
        ),
      ],
    );
  }
}
