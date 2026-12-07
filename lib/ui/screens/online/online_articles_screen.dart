import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:werkkern_client/werkkern_client.dart';
import 'package:werkkern_core/werkkern_core.dart';

import '../../../domain/services/online_session.dart';
import '../../widgets/article_group_filter.dart';
import '../../widgets/article_group_delete_dialog.dart';
import '../../widgets/barcode_scanner.dart';
import 'online_form.dart';
import 'online_storage_screen.dart' show onlineBinOptions;

/// Artikel der Online-Firma (wie offline A1): Liste mit Knopf
/// „Artikelgruppen“; Lieferanten haben wie offline einen eigenen Bereich
/// ([OnlineSuppliersScreen]). Lesen mit `articles.read`, Pflege mit
/// `articles.write`.
class OnlineArticlesScreen extends StatefulWidget {
  const OnlineArticlesScreen({super.key, required this.session});
  final OnlineSession session;

  @override
  State<OnlineArticlesScreen> createState() => _OnlineArticlesScreenState();
}

class _OnlineArticlesScreenState extends State<OnlineArticlesScreen> {
  late final Future<bool> _smallBusiness = widget.session.client.companyProfile()
      .then((profile) => profile.smallBusinessExempt);

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _smallBusiness,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Center(child: Text(describeOnlineError(snapshot.error!)));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      return _ArticleList(session: widget.session, smallBusiness: snapshot.data!);
    },
  );
}

/// Lieferanten der Online-Firma — eigener Bereich wie offline.
class OnlineSuppliersScreen extends StatelessWidget {
  const OnlineSuppliersScreen({super.key, required this.session});
  final OnlineSession session;

  @override
  Widget build(BuildContext context) => _SupplierList(session: session);
}

/// Artikelgruppen mit Aufschlag — wie offline eine Unterseite des
/// Artikelbereichs.
class OnlineArticleGroupsScreen extends StatelessWidget {
  const OnlineArticleGroupsScreen({super.key, required this.session});
  final OnlineSession session;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Artikelgruppen')),
        body: _GroupList(session: session),
      );
}

String _price(int? cents, {required bool smallBusiness}) => cents == null
    ? 'kein Preis'
    : '${Money.fromCents(cents)} ${smallBusiness ? 'brutto' : 'netto'}';

/// Bestand unter dem Mindestbestand (Mengen als Dezimaltext).
bool isBelowMinimum(OnlineArticle a) =>
    a.minimumStock != null && Decimal.parse(a.stockQuantity) < Decimal.parse(a.minimumStock!);

/// Dezimaltext ("2.5") in deutscher Schreibweise.
String formatQuantity(String value) => value.replaceAll('.', ',');

const stockMovementTypeLabels = {
  'documentBooking': 'Dokument',
  'purchaseOrderReceipt': 'Wareneingang',
  'inventoryCorrection': 'Inventur/Korrektur',
  'creditNoteReturn': 'Gutschrift-Rückbuchung',
  'transfer': 'Umlagerung',
};

Future<OnlineArticle?> editOnlineArticle(BuildContext context, OnlineSession session,
    [OnlineArticle? existing, bool smallBusiness = false]) async {
  final client = session.client;
  final groups = await client.articleGroups();
  final suppliers = await client.suppliers();
  if (!context.mounted) return null;
  final values = await showOnlineForm(
    context,
    title: existing == null ? 'Neuer Artikel' : 'Artikel bearbeiten',
    fields: [
      OnlineField('name', 'Bezeichnung', required: true, initial: existing?.name),
      OnlineField('unit', 'Einheit', initial: existing?.unit),
      OnlineField(
        'barcode',
        'Barcode (optional)',
        initial: existing?.barcode,
        scannable: true,
        helper: 'Code der Verpackung — nur zur Erkennung, keine Menge.',
      ),
      OnlineField(
        'articleGroupId',
        'Artikelgruppe',
        type: OnlineFieldType.choice,
        initial: existing?.articleGroupId,
        options: {for (final g in groups) g.id: '${g.name} (+${g.markupPercent.toStringAsFixed(1).replaceAll('.', ',')} %)'},
      ),
      OnlineField(
        'defaultSupplierId',
        'Standardlieferant',
        type: OnlineFieldType.choice,
        initial: existing?.defaultSupplierId,
        options: {for (final s in suppliers) s.id: s.name},
        helper: 'Sein Einkaufspreis × Gruppenaufschlag ergibt den Verkaufspreis.',
      ),
      OnlineField(
        'salePriceCents',
        smallBusiness ? 'Manueller Verkaufspreis (brutto)' : 'Manueller Verkaufspreis (netto)',
        type: OnlineFieldType.money,
        initial: existing?.salePriceCents,
        helper: 'Leer lassen, um zu kalkulieren.',
      ),
      if (session.modules.contains('lagerbestand'))
        OnlineField('minimumStock', 'Mindestbestand', type: OnlineFieldType.decimal, initial: existing?.minimumStock),
      OnlineField('active', 'Aktiv', type: OnlineFieldType.toggle, initial: existing?.active ?? true),
    ],
  );
  if (values == null || !context.mounted) return null;
  OnlineArticle? saved;
  await runOnline(context, () async {
    saved = await client.saveArticle(OnlineArticle(
      id: existing?.id ?? '',
      name: values['name'] as String,
      unit: values['unit'] as String?,
      salePriceCents: values['salePriceCents'] as int?,
      active: values['active'] as bool,
      articleGroupId: values['articleGroupId'] as String?,
      defaultSupplierId: values['defaultSupplierId'] as String?,
      // Ohne Lagermodul bleibt ein gesetzter Mindestbestand erhalten.
      minimumStock: values.containsKey('minimumStock') ? values['minimumStock'] as String? : existing?.minimumStock,
      barcode: values['barcode'] as String?,
    ));
  });
  return saved;
}

class _ArticleList extends StatefulWidget {
  const _ArticleList({required this.session, required this.smallBusiness});
  final OnlineSession session;
  final bool smallBusiness;

  @override
  State<_ArticleList> createState() => _ArticleListState();
}

class _ArticleListState extends State<_ArticleList> {
  /// A1-Nachtrag (Kay, 15.11.2026): Gruppenfilter wie offline — nur Anzeige.
  ArticleGroupFilter _filter = const AllArticleGroups();
  List<OnlineArticleGroup> _groups = const [];
  bool _hasUngrouped = false;

  /// C5.4: Filter nach Lagerort (`null` = alle, `''` = ohne Platz).
  String? _locationFilter;
  List<OnlineStorageLocation> _locations = const [];
  Set<String> _unassigned = const {};

  Future<List<OnlineArticle>> _load(String query) async {
    final client = widget.session.client;
    final all = await client.articles(query: query);
    try {
      _groups = await client.articleGroups();
    } on Exception {
      // Ohne Gruppenliste bleibt der Filter verborgen.
    }
    if (widget.session.modules.contains('lagerbestand') && widget.session.can('stock.read')) {
      try {
        final storage = await client.storageLocations();
        _locations = storage.locations;
        _unassigned = storage.unassignedArticleIds;
      } on Exception {
        // Ohne Lagerorte bleibt der Filter verborgen.
      }
    }
    _hasUngrouped = all.any((a) => a.articleGroupId == null);
    final atLocation = _locationFilter == null
        ? null
        : _locationFilter!.isEmpty
            ? _unassigned
            : _locations.where((l) => l.id == _locationFilter).firstOrNull?.articleIds ?? const <String>{};
    return [
      for (final a in all)
        if (_filter.matches(a.articleGroupId) && (atLocation == null || atLocation.contains(a.id))) a,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final smallBusiness = widget.smallBusiness;
    final canWrite = session.can('articles.write');
    final showStock = session.modules.contains('lagerbestand');
    return OnlineListView<OnlineArticle>(
      load: _load,
      header: (context, items, reload) => _groups.isEmpty && _locations.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_groups.isNotEmpty)
                    SizedBox(
                      width: 280,
                      child: ArticleGroupFilterField(
                        groups: [for (final g in _groups) (id: g.id, name: g.name)],
                        hasUngrouped: _hasUngrouped,
                        value: _filter,
                        onChanged: (value) {
                          setState(() => _filter = value);
                          reload();
                        },
                      ),
                    ),
                  if (_locations.isNotEmpty)
                    SizedBox(
                      width: 280,
                      child: DropdownButtonFormField<String?>(
                        key: const Key('online-article-location-filter'),
                        isExpanded: true,
                        initialValue: _locationFilter,
                        decoration: const InputDecoration(prefixIcon: Icon(Icons.warehouse_outlined), labelText: 'Lagerort'),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('Alle Lagerorte')),
                          for (final l in _locations) DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
                          const DropdownMenuItem<String?>(value: '', child: Text('Platz noch nicht zugeordnet')),
                        ],
                        onChanged: (v) {
                          setState(() => _locationFilter = v);
                          reload();
                        },
                      ),
                    ),
                ],
              ),
            ),
      emptyText: _filter is AllArticleGroups && _locationFilter == null
          ? 'Noch keine Artikel angelegt.'
          : 'Keine Artikel für diese Auswahl.',
      appBar: (context, reload) => AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Artikel'),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_scanner),
            tooltip: 'Barcode scannen',
            onPressed: () async {
              final code = await barcodeScanner(context);
              if (code == null || !context.mounted) return;
              OnlineArticle? article;
              await runOnline(context, () async => article = await session.client.articleByBarcode(code));
              if (!context.mounted) return;
              if (article == null) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Kein Artikel mit Barcode $code.')));
                return;
              }
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => OnlineArticleDetailScreen(session: session, articleId: article!.id)),
              );
              reload();
            },
          ),
          IconButton(
            icon: const Icon(Icons.category_outlined),
            tooltip: 'Artikelgruppen',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => OnlineArticleGroupsScreen(session: session)),
              );
              reload();
            },
          ),
        ],
      ),
      searchHint: 'Artikel suchen',
      itemBuilder: (context, a, reload) {
        // Wie offline: Artikel unter Mindestbestand rot markieren.
        final lowStock = showStock && isBelowMinimum(a);
        final error = Theme.of(context).colorScheme.error;
        return Card(
          child: ListTile(
            leading: Icon(Icons.inventory_2_outlined, color: lowStock ? error : null),
            title: Text(a.name),
            subtitle: Text(
              [
                ?a.unit,
                if (a.articleGroupName != null) a.articleGroupName!,
                if (showStock) 'Bestand: ${formatQuantity(a.stockQuantity)}${lowStock ? ' (unter Mindestbestand!)' : ''}',
              ].join(' · '),
              style: lowStock ? TextStyle(color: error) : null,
            ),
            trailing: Text(a.effectiveSalePriceCents == null
                ? '–'
                : '${Money.fromCents(a.effectiveSalePriceCents!)} ${smallBusiness ? 'brutto' : 'netto'}'),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => OnlineArticleDetailScreen(session: session, articleId: a.id)),
              );
              reload();
            },
          ),
        );
      },
      floatingActionButton: canWrite
          ? (reload) => Builder(
                builder: (context) => FloatingActionButton.extended(
                  heroTag: 'online-articles-fab',
                  onPressed: () async {
                    if (await editOnlineArticle(context, session, null, smallBusiness) != null) reload();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Artikel anlegen'),
                ),
              )
          : null,
    );
  }
}

/// Artikel mit Einkaufspreisen je Lieferant und Kalkulation.
class OnlineArticleDetailScreen extends StatefulWidget {
  const OnlineArticleDetailScreen({super.key, required this.session, required this.articleId});
  final OnlineSession session;
  final String articleId;

  @override
  State<OnlineArticleDetailScreen> createState() => _OnlineArticleDetailScreenState();
}

class _OnlineArticleDetailScreenState extends State<OnlineArticleDetailScreen> {
  late Future<(OnlineArticle, List<OnlineArticlePrice>, List<OnlineSupplier>)> _future = _load();
  late final Future<bool> _smallBusiness = widget.session.client.companyProfile()
      .then((profile) => profile.smallBusinessExempt);

  bool get _showStock => widget.session.modules.contains('lagerbestand') && widget.session.can('stock.read');

  Future<(OnlineArticle, List<OnlineArticlePrice>, List<OnlineSupplier>)> _load() async {
    final client = widget.session.client;
    return (
      await client.article(widget.articleId),
      await client.articlePrices(widget.articleId),
      await client.suppliers(),
    );
  }

  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _correctStock(OnlineArticle article) async {
    final values = await showOnlineForm(
      context,
      title: 'Bestand korrigieren',
      submitLabel: 'Buchen',
      fields: [
        OnlineField('counted', 'Gezählter Bestand', type: OnlineFieldType.decimal, required: true, initial: article.stockQuantity),
        const OnlineField('reason', 'Grund', required: true, helper: 'Wird als Inventur dokumentiert.'),
      ],
    );
    if (values == null || !mounted) return;
    if (await runOnline(
      context,
      () => widget.session.client.correctStock(
        article.id,
        countedQuantity: values['counted'] as String,
        reason: values['reason'] as String,
      ),
      success: 'Bestand gebucht.',
    )) {
      _reload();
    }
  }

  Future<void> _editPrice(List<OnlineSupplier> suppliers, [OnlineArticlePrice? existing]) async {
    final values = await showOnlineForm(
      context,
      title: 'Einkaufspreis setzen',
      fields: [
        OnlineField(
          'supplierId',
          'Lieferant',
          type: OnlineFieldType.choice,
          required: true,
          initial: existing?.supplierId,
          options: {for (final s in suppliers) s.id: s.name},
        ),
        OnlineField(
          'price',
          'Einkaufspreis je Bestelleinheit',
          type: OnlineFieldType.money,
          required: true,
          initial: existing?.purchasePriceCents,
        ),
        // A1/C5-Nachtrag (Kay, 07.12.2026): Packung beim Lieferanten.
        OnlineField('gross', 'Preis ist brutto', type: OnlineFieldType.toggle, initial: existing?.priceIsGross ?? false),
        OnlineField(
          'vat',
          'USt-Satz (%)',
          type: OnlineFieldType.decimal,
          initial: (existing?.vatRatePercent ?? 19).toString(),
        ),
        OnlineField('orderUnit', 'Bestelleinheit', initial: existing?.orderUnit, helper: 'z. B. Packung, Karton; leer = Artikeleinheit'),
        OnlineField(
          'packQuantity',
          'Inhalt je Bestelleinheit',
          type: OnlineFieldType.decimal,
          initial: existing?.packQuantity,
          helper: 'In Artikeleinheiten, z. B. 100 Stück; leer = 1. Lager und Kundenbelege zählen in Artikeleinheiten.',
        ),
        OnlineField(
          'number',
          'Lieferantenartikelnummer',
          initial: existing?.supplierArticleNumber,
          helper: 'Nur für Bestellungen bei diesem Lieferanten, nie auf Kundenbelegen.',
        ),
      ],
    );
    if (values == null || !mounted) return;
    if (await runOnline(
      context,
      () => widget.session.client.setArticlePrice(
        widget.articleId,
        values['supplierId'] as String,
        values['price'] as int,
        supplierArticleNumber: (values['number'] as String?) ?? '',
        withPackaging: true,
        orderUnit: values['orderUnit'] as String?,
        packQuantity: values['packQuantity'] as String?,
        priceIsGross: values['gross'] as bool? ?? false,
        vatRatePercent: double.tryParse((values['vat'] as String?) ?? '') ?? 19,
      ),
    )) {
      _reload();
    }
  }

  Future<void> _toggleActive(OnlineArticle a) async {
    if (await runOnline(
      context,
      () => widget.session.client.saveArticle(OnlineArticle(
        id: a.id,
        name: a.name,
        unit: a.unit,
        salePriceCents: a.salePriceCents,
        active: !a.active,
        articleGroupId: a.articleGroupId,
        defaultSupplierId: a.defaultSupplierId,
        minimumStock: a.minimumStock,
      )),
    )) {
      _reload();
    }
  }

  /// Bestandsbewegungen als Dialog wie offline (Knopf „Bewegungen“).
  Future<void> _showMovements(OnlineArticle article) async {
    List<OnlineStockMovement>? movements;
    if (!await runOnline(context, () async => movements = await widget.session.client.stockMovements(articleId: article.id))) {
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Bewegungen: ${article.name}'),
        content: SizedBox(
          width: 420,
          child: movements!.isEmpty
              ? const Text('Noch keine Bestandsbewegungen.')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final m in movements!)
                      ListTile(
                        dense: true,
                        title: Text('${m.quantityDelta.startsWith('-') ? '' : '+'}${formatQuantity(m.quantityDelta)} → '
                            '${formatQuantity(m.resultingQuantity)}'),
                        subtitle: Text([
                          stockMovementTypeLabels[m.type] ?? m.type,
                          if (m.referenceLabel != null) m.referenceLabel!,
                          if (m.note != null) m.note!,
                          formatOnlineDate(m.createdAt.toLocal()),
                        ].join(' · ')),
                      ),
                  ],
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = widget.session.can('articles.write');
    return FutureBuilder<(OnlineArticle, List<OnlineArticlePrice>, List<OnlineSupplier>)>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final article = data?.$1;
        return Scaffold(
          appBar: AppBar(
            title: Text(article == null ? 'Artikel' : article.active ? article.name : '${article.name} (deaktiviert)'),
            actions: [
              if (canWrite && article != null) ...[
                IconButton(
                  tooltip: 'Bearbeiten',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final smallBusiness = await _smallBusiness;
                    if (!context.mounted) return;
                    if (await editOnlineArticle(context, widget.session, article, smallBusiness) != null) _reload();
                  },
                ),
                IconButton(
                  icon: Icon(article.active ? Icons.block_outlined : Icons.check_circle_outline),
                  tooltip: article.active ? 'Deaktivieren' : 'Aktivieren',
                  onPressed: () => _toggleActive(article),
                ),
              ],
            ],
          ),
          body: snapshot.hasError
              ? Center(child: Text(describeOnlineError(snapshot.error!)))
              : data == null
                  ? const Center(child: CircularProgressIndicator())
                  : _body(data.$1, data.$2, data.$3, canWrite),
          floatingActionButton: canWrite && data != null && data.$3.isNotEmpty
              ? FloatingActionButton.extended(
                  heroTag: 'online-article-detail-fab',
                  onPressed: () => _editPrice(data.$3),
                  icon: const Icon(Icons.add),
                  label: const Text('Einkaufspreis setzen'),
                )
              : null,
        );
      },
    );
  }

  /// Aufbau wie offline (`article_detail_screen.dart`): Verkaufspreis,
  /// Lagerbestand mit „Bewegungen“/„Bestand korrigieren“, darunter die
  /// Einkaufspreise je Lieferant (Stern = Standardlieferant).
  Widget _body(OnlineArticle article, List<OnlineArticlePrice> prices, List<OnlineSupplier> suppliers, bool canWrite) {
    final theme = Theme.of(context);
    final low = isBelowMinimum(article);
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 88),
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FutureBuilder<bool>(
                future: _smallBusiness,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text(describeOnlineError(snapshot.error!));
                  if (!snapshot.hasData) return const CircularProgressIndicator();
                  final smallBusiness = snapshot.data!;
                  final basis = smallBusiness ? 'Brutto' : 'Netto';
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      article.effectiveSalePriceCents == null
                          ? 'Verkaufspreis: unbekannt (kein Standardlieferant/Einkaufspreis)'
                          : article.salePriceCents != null
                              ? '$basis-Verkaufspreis (manuell): ${Money.fromCents(article.salePriceCents!)}'
                              : 'Kalkulierter $basis-Verkaufspreis: ${Money.fromCents(article.effectiveSalePriceCents!)}',
                      style: theme.textTheme.titleMedium,
                    ),
                    if (article.salePriceCents != null)
                      Text(
                        'Kalkuliert: ${_price(article.calculatedSalePriceCents, smallBusiness: smallBusiness)}'
                        '${article.articleGroupName == null ? '' : ' (Gruppe ${article.articleGroupName})'}',
                        style: theme.textTheme.bodySmall,
                      ),
                  ]);
                },
              ),
              if (_showStock) ...[
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Lagerbestand: ${formatQuantity(article.stockQuantity)}'
                      '${article.unit == null ? '' : ' ${article.unit}'}'
                      '${article.minimumStock == null ? '' : ' (Mindestbestand: ${formatQuantity(article.minimumStock!)})'}',
                      style: TextStyle(color: low ? theme.colorScheme.error : null, fontWeight: FontWeight.w600),
                    ),
                    TextButton(onPressed: () => _showMovements(article), child: const Text('Bewegungen')),
                    if (widget.session.can('stock.write'))
                      TextButton(onPressed: () => _correctStock(article), child: const Text('Bestand korrigieren')),
                  ],
                ),
                // C5.4: Bestand je Platz, Standardplatz, Umlagern.
                _OnlineBinStockSection(
                  key: ValueKey('bins-${article.id}-${article.stockQuantity}'),
                  session: widget.session,
                  articleId: article.id,
                  onChanged: _reload,
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        if (prices.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Noch keine Lieferantenpreise hinterlegt.'))),
        for (final p in prices)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Card(
              child: ListTile(
                leading: Icon(
                  p.supplierId == article.defaultSupplierId ? Icons.star : Icons.local_shipping_outlined,
                  color: p.supplierId == article.defaultSupplierId ? Colors.amber[700] : null,
                ),
                title: Text(p.supplierName ?? '(unbekannt)'),
                subtitle: Text([
                  if (p.supplierId == article.defaultSupplierId) 'Standardlieferant',
                  if (p.supplierArticleNumber != null) 'Art.-Nr. ${p.supplierArticleNumber}',
                  // A1/C5-Nachtrag: Bestelleinheit und Stückkosten.
                  'je ${orderUnitLabel(orderUnit: p.orderUnit, packQuantity: p.packQuantity == null ? null : Decimal.tryParse(p.packQuantity!), articleUnit: article.unit)}'
                      '${p.priceIsGross ? ' brutto' : ' netto'}',
                  if (p.packQuantity != null)
                    '≙ ${SupplierPriceBasis(priceCents: p.purchasePriceCents, packQuantity: Decimal.tryParse(p.packQuantity!), isGross: p.priceIsGross, vatRatePercent: p.vatRatePercent).unitCost(smallBusinessExempt: false)}/${article.unit ?? 'Einheit'} netto',
                ].join(' · ')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(Money.fromCents(p.purchasePriceCents).toString()),
                    if (canWrite)
                      IconButton(
                        tooltip: 'Preis entfernen',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (await runOnline(
                            context,
                            () => widget.session.client.removeArticlePrice(article.id, p.supplierId),
                          )) {
                            _reload();
                          }
                        },
                      ),
                  ],
                ),
                onTap: canWrite ? () => _editPrice(suppliers, p) : null,
              ),
            ),
          ),
        if (canWrite && suppliers.isEmpty)
          const Padding(padding: EdgeInsets.all(16), child: Text('Für Einkaufspreise erst einen Lieferanten anlegen.')),
      ],
    );
  }
}

class _SupplierList extends StatelessWidget {
  const _SupplierList({required this.session});
  final OnlineSession session;

  Future<bool> _edit(BuildContext context, [OnlineSupplier? existing]) async {
    final values = await showOnlineForm(
      context,
      title: existing == null ? 'Neuer Lieferant' : 'Lieferant bearbeiten',
      fields: [
        OnlineField('name', 'Name', required: true, initial: existing?.name),
        OnlineField('address', 'Anschrift', type: OnlineFieldType.multiline, initial: existing?.address),
        OnlineField('contactPerson', 'Ansprechpartner', initial: existing?.contactPerson),
        OnlineField('email', 'E-Mail', initial: existing?.email),
        OnlineField('phone', 'Telefon', initial: existing?.phone),
        OnlineField('vatId', 'USt-IdNr.', initial: existing?.vatId),
        OnlineField('minimumOrderQuantity', 'Mindestbestellmenge', type: OnlineFieldType.decimal, initial: existing?.minimumOrderQuantity),
        OnlineField('deliveryTerms', 'Lieferbedingungen', initial: existing?.deliveryTerms),
        // C5.2-Nachtrag: Text, führende Nullen bleiben.
        OnlineField(
          'ourCustomerNumber',
          'Unsere Kundennummer beim Lieferanten',
          initial: existing?.ourCustomerNumber,
          helper: 'Erscheint auf jeder Bestellung an diesen Lieferanten.',
        ),
        OnlineField('notes', 'Notizen', type: OnlineFieldType.multiline, initial: existing?.notes),
      ],
    );
    if (values == null || !context.mounted) return false;
    return runOnline(
      context,
      () => session.client.saveSupplier(OnlineSupplier(
        id: existing?.id ?? '',
        name: values['name'] as String,
        address: values['address'] as String?,
        contactPerson: values['contactPerson'] as String?,
        email: values['email'] as String?,
        phone: values['phone'] as String?,
        vatId: values['vatId'] as String?,
        minimumOrderQuantity: values['minimumOrderQuantity'] as String?,
        deliveryTerms: values['deliveryTerms'] as String?,
        ourCustomerNumber: values['ourCustomerNumber'] as String?,
        notes: values['notes'] as String?,
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = session.can('articles.write');
    return OnlineListView<OnlineSupplier>(
      load: (q) => session.client.suppliers(query: q),
      emptyText: 'Noch keine Lieferanten angelegt.',
      searchHint: 'Lieferanten suchen',
      itemBuilder: (context, s, reload) => Card(
        child: ListTile(
          leading: const Icon(Icons.local_shipping_outlined),
          title: Text(s.name),
          // Wie offline: Anschrift als Untertitel.
          subtitle: s.address == null ? null : Text(s.address!),
          trailing: canWrite
              ? IconButton(
                  tooltip: 'Lieferant löschen',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirmOnline(
                      context,
                      'Lieferant löschen?',
                      'Seine Einkaufspreise werden entfernt; Artikel verlieren ihn als Standardlieferanten.',
                    )) {
                      return;
                    }
                    if (context.mounted && await runOnline(context, () => session.client.deleteSupplier(s.id))) reload();
                  },
                )
              : null,
          onTap: canWrite
              ? () async {
                  if (await _edit(context, s)) reload();
                }
              : null,
        ),
      ),
      floatingActionButton: canWrite
          ? (reload) => Builder(
                builder: (context) => FloatingActionButton.extended(
                  heroTag: 'online-suppliers-fab',
                  onPressed: () async {
                    if (await _edit(context)) reload();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Lieferant anlegen'),
                ),
              )
          : null,
    );
  }
}

class _GroupList extends StatelessWidget {
  const _GroupList({required this.session});
  final OnlineSession session;

  Future<bool> _edit(BuildContext context, [OnlineArticleGroup? existing]) async {
    final values = await showOnlineForm(
      context,
      title: existing == null ? 'Neue Artikelgruppe' : 'Artikelgruppe bearbeiten',
      fields: [
        OnlineField('name', 'Name', required: true, initial: existing?.name),
        OnlineField(
          'markup',
          'Aufschlag in %',
          type: OnlineFieldType.decimal,
          required: true,
          initial: existing?.markupPercent.toString(),
        ),
      ],
    );
    if (values == null || !context.mounted) return false;
    return runOnline(
      context,
      () => session.client.saveArticleGroup(
        id: existing?.id,
        name: values['name'] as String,
        markupPercent: double.parse(values['markup'] as String),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = session.can('articles.write');
    return OnlineListView<OnlineArticleGroup>(
      load: (_) => session.client.articleGroups(),
      emptyText: 'Noch keine Artikelgruppen angelegt.',
      itemBuilder: (context, g, reload) => Card(
        child: ListTile(
          leading: const Icon(Icons.category_outlined),
          title: Text(g.name),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('+${g.markupPercent.toStringAsFixed(1).replaceAll('.', ',')} %'),
              if (canWrite)
                IconButton(
                  tooltip: 'Gruppe löschen',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    int? count;
                    if (!await runOnline(context, () async { count = await session.client.articleGroupImpact(g.id); })) return;
                    if (!context.mounted) return;
                    final choice = await showArticleGroupDeleteDialog(context, g.name, count!);
                    if (choice == null || !context.mounted) return;
                    if (await runOnline(context, () => session.client.deleteArticleGroup(g.id,
                        deleteArticles: choice == DeleteGroupChoice.deleteArticles, expectedCount: count!))) {
                      reload();
                    }
                  },
                )
            ],
          ),
          onTap: canWrite
              ? () async {
                  if (await _edit(context, g)) reload();
                }
              : null,
        ),
      ),
      floatingActionButton: canWrite
          ? (reload) => Builder(
                builder: (context) => FloatingActionButton.extended(
                  heroTag: 'online-groups-fab',
                  onPressed: () async {
                    if (await _edit(context)) reload();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Gruppe anlegen'),
                ),
              )
          : null,
    );
  }
}

/// C5.4-Nachtrag (Kay, 16.11.2026): Platzbestände eines Artikels mit
/// Standardplatz und Umlagerung — wie offline.
class _OnlineBinStockSection extends StatefulWidget {
  const _OnlineBinStockSection({super.key, required this.session, required this.articleId, required this.onChanged});
  final OnlineSession session;
  final String articleId;
  final VoidCallback onChanged;

  @override
  State<_OnlineBinStockSection> createState() => _OnlineBinStockSectionState();
}

class _OnlineBinStockSectionState extends State<_OnlineBinStockSection> {
  late Future<(List<OnlineStorageLocation>, OnlineArticleBinStock)> _future = _load();

  Future<(List<OnlineStorageLocation>, OnlineArticleBinStock)> _load() async {
    final client = widget.session.client;
    return ((await client.storageLocations()).locations, await client.articleBinStock(widget.articleId));
  }

  Future<void> _defaultBin(List<OnlineStorageLocation> locations, OnlineArticleBinStock stock) async {
    final values = await showOnlineForm(
      context,
      title: 'Standardplatz',
      fields: [
        OnlineField(
          'bin',
          'Standardplatz',
          type: OnlineFieldType.choice,
          required: true,
          initial: stock.defaultBinId ?? '',
          options: onlineBinOptions(locations, unassignedLabel: 'Kein Standardplatz'),
        ),
      ],
    );
    if (values == null || !mounted) return;
    final bin = values['bin'] as String?;
    if (await runOnline(context, () => widget.session.client.setDefaultBin(widget.articleId, bin == null || bin.isEmpty ? null : bin))) {
      setState(() {
        _future = _load();
      });
    }
  }

  Future<void> _transfer(List<OnlineStorageLocation> locations, OnlineArticleBinStock stock) async {
    final quantities = {for (final s in stock.stocks) s.binKey: s.quantity};
    final options = onlineBinOptions(locations, quantities: quantities);
    final from = stock.stocks.where((s) => !s.quantity.startsWith('-') && s.quantity != '0').firstOrNull?.binKey ?? '';
    final values = await showOnlineForm(
      context,
      title: 'Umlagern',
      submitLabel: 'Umlagern',
      fields: [
        OnlineField('from', 'Von', type: OnlineFieldType.choice, required: true, initial: from, options: options),
        OnlineField(
          'to',
          'Nach',
          type: OnlineFieldType.choice,
          required: true,
          initial: stock.defaultBinId ?? (locations.expand((l) => l.bins).firstOrNull?.id ?? ''),
          options: options,
        ),
        const OnlineField('quantity', 'Menge', type: OnlineFieldType.decimal, required: true),
      ],
    );
    if (values == null || !mounted) return;
    final fromKey = (values['from'] as String?) ?? '';
    final toKey = (values['to'] as String?) ?? '';
    if (fromKey == toKey) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Zwei verschiedene Plätze wählen.')));
      return;
    }
    if (await runOnline(
      context,
      () => widget.session.client.transferStock(
        widget.articleId,
        fromBinKey: fromKey,
        toBinKey: toKey,
        quantity: values['quantity'] as String,
      ),
      success: 'Umgelagert.',
    )) {
      // Gesamtbestand bleibt gleich — Platzbestände selbst neu laden.
      setState(() {
        _future = _load();
      });
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<OnlineStorageLocation>, OnlineArticleBinStock)>(
      future: _future,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        final (locations, stock) = snapshot.data!;
        if (locations.every((l) => l.bins.isEmpty)) return const SizedBox.shrink();
        final canWrite = widget.session.can('stock.write');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final s in stock.stocks)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Text(
                  '${s.label}: ${formatQuantity(s.quantity)}${s.binKey == stock.defaultBinId ? ' (Standardplatz)' : ''}',
                  style: TextStyle(color: s.binKey.isEmpty ? Theme.of(context).colorScheme.tertiary : null),
                ),
              ),
            if (canWrite)
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    key: const Key('online-article-default-bin'),
                    onPressed: () => _defaultBin(locations, stock),
                    icon: const Icon(Icons.push_pin_outlined, size: 18),
                    label: const Text('Standardplatz'),
                  ),
                  TextButton.icon(
                    key: const Key('online-article-transfer'),
                    onPressed: () => _transfer(locations, stock),
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('Umlagern'),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
