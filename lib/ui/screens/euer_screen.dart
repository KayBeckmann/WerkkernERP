import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/database/database.dart';
import '../../data/database/tables.dart';
import '../../data/repositories/expense_category_repository.dart';
import '../../data/repositories/expense_repository.dart';
import '../../data/repositories/invoice_repository.dart';
import '../../data/repositories/vehicle_repository.dart';
import '../../domain/services/active_company_service.dart';
import '../../domain/services/dashboard_service.dart' show InvoiceWithGross;
import '../../domain/services/euer_service.dart';

/// C14.3 EÜR-Übersicht (Kay-Priorisierungsentscheidung 2026-10-18,
/// dritter Baustein der vollen Buchhaltung). Siehe ausführlichen
/// Disclaimer in `euer_service.dart` — **keine steuerliche EÜR**, nur
/// eine interne Übersicht aus den bereits erfassten Einnahmen/Ausgaben.
class EuerScreen extends StatefulWidget {
  const EuerScreen({super.key});

  @override
  State<EuerScreen> createState() => _EuerScreenState();
}

/// Zeitraum: ein Jahr, optional ein Monat daraus — wie online
/// (P4-Paritätsdurchgang: auch zurückliegende Jahre und Monate).
class _Period {
  const _Period(this.year, [this.month]);
  final int year;
  final int? month;
  DateTime get start => DateTime(year, month ?? 1);
  DateTime get end => month == null ? DateTime(year, 12, 31) : DateTime(year, month! + 1, 0);
  String get label => month == null ? '$year' : '${month.toString().padLeft(2, '0')}/$year';
  _Period get previous => month == null ? _Period(year - 1) : month == 1 ? _Period(year - 1, 12) : _Period(year, month! - 1);
  _Period get next => month == null ? _Period(year + 1) : month == 12 ? _Period(year + 1, 1) : _Period(year, month! + 1);
}

class _EuerData {
  const _EuerData({
    required this.invoices,
    required this.expenses,
    required this.categoryById,
    required this.vehicleCostEntries,
  });
  final List<InvoiceWithGross> invoices;
  final List<Expense> expenses;
  final Map<String, ExpenseCategory> categoryById;

  /// Leer, wenn C6 Fuhrpark nicht aktiviert ist.
  final List<VehicleCostEntry> vehicleCostEntries;
}

class _EuerScreenState extends State<EuerScreen> {
  late Future<_EuerData> _future;
  _Period _period = _Period(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_EuerData> _load() async {
    // Provider-Zugriffe VOR dem ersten await — siehe dieselbe
    // Begründung in dashboard_screen.dart.
    final company = context.read<ActiveCompanyService>().active!;
    final invoiceRepo = context.read<InvoiceRepository>();
    final expenseRepo = context.read<ExpenseRepository>();
    final categoryRepo = context.read<ExpenseCategoryRepository>();
    final vehicleRepo = context.read<VehicleRepository>();

    final allInvoices = [
      ...await invoiceRepo.listAllForCompany(company.id),
      ...await invoiceRepo.listAllForCompany(company.id, kind: DocumentKind.creditNote),
    ];
    final finalized = allInvoices.where((i) => i.status == InvoiceStatus.finalized).toList();
    final withGross = <InvoiceWithGross>[];
    for (final invoice in finalized) {
      final totals = await invoiceRepo.totalsFor(invoice.id);
      withGross.add(InvoiceWithGross(invoice: invoice, gross: totals.totalGross));
    }

    final expenses = await expenseRepo.listForCompany(company.id);
    final categories = await categoryRepo.listForCompany(company.id);
    // Fuhrpark (Kay-Entscheidung 2026-10-19: "auf Gemeinkosten gerechnet,
    // nicht auf die Projekte") nur laden, wenn das Modul aktiviert ist.
    final vehicleCostEntries =
        company.fleetEnabled ? await vehicleRepo.listAllCostsForCompany(company.id) : const <VehicleCostEntry>[];

    return _EuerData(
      invoices: withGross,
      expenses: expenses,
      categoryById: {for (final c in categories) c.id: c},
      vehicleCostEntries: vehicleCostEntries,
    );
  }

  void _reload() => setState(() {
        _future = _load();
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('EÜR-Übersicht'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_outlined),
            tooltip: 'Aktualisieren',
            onPressed: _reload,
          ),
        ],
      ),
      body: FutureBuilder<_EuerData>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!;
          final summary = computeEuerSummary(
            allFinalizedInvoices: data.invoices,
            allExpenses: data.expenses,
            categoryById: data.categoryById,
            periodStart: _period.start,
            periodEnd: _period.end,
            allVehicleCostEntries: data.vehicleCostEntries,
          );

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Zurück',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => setState(() => _period = _period.previous),
                  ),
                  Expanded(
                    child: Center(child: Text(_period.label, style: Theme.of(context).textTheme.titleMedium)),
                  ),
                  IconButton(
                    tooltip: 'Weiter',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => setState(() => _period = _period.next),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _period = _period.month == null
                        ? _Period(_period.year, DateTime.now().month)
                        : _Period(_period.year)),
                    child: Text(_period.month == null ? 'Monat' : 'Jahr'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Keine steuerliche Einnahmen-Überschuss-Rechnung — nur eine interne '
                        'Übersicht aus bereits erfassten Rechnungen/Belegen (z. B. ohne '
                        'Abschreibungen). Keine Rechtsprüfung.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      _row(context, 'Einnahmen', summary.totalIncome.toString()),
                      _row(context, 'Ausgaben', summary.totalExpenses.toString()),
                      const Divider(),
                      _row(
                        context,
                        'Überschuss',
                        summary.surplus.toString(),
                        bold: true,
                        negative: summary.surplus.cents < 0,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (summary.expensesByCategory.isNotEmpty) ...[
                Text('Ausgaben nach Kategorie', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                for (final category in summary.expensesByCategory)
                  ListTile(
                    title: Text(category.categoryLabel),
                    subtitle: category.skr03Account == null
                        ? null
                        : Text('SKR03-Konto ${category.skr03Account}'),
                    trailing: Text(category.total.toString()),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value, {bool bold = false, bool negative = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: negative ? Theme.of(context).colorScheme.error : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label, style: style), Text(value, style: style)],
      ),
    );
  }
}
