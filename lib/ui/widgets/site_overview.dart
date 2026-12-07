import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show Money, revenueSignForKind;

import 'customer_sites.dart';
import 'section_label.dart';

/// Ein Beleg in der Standortübersicht — offline und online gleich.
class SiteDocumentRow {
  const SiteDocumentRow({
    required this.id,
    required this.kind,
    required this.kindLabel,
    this.number,
    required this.date,
    required this.grossCents,
    required this.isDraft,
  });
  final String id;

  /// `invoice`, `creditNote`, `quote` … (für den Umsatz).
  final String kind;
  final String kindLabel;
  final String? number;
  final DateTime date;
  final int grossCents;
  final bool isDraft;
}

/// Was die Standortübersicht anzeigt; von Offline- und Online-Modus geladen.
class SiteOverviewData {
  const SiteOverviewData({this.documents = const [], this.projects = const [], this.contacts = const []});
  final List<SiteDocumentRow> documents;

  /// Projektbezeichnungen, z. B. „26/03 · Sanierung“.
  final List<String> projects;

  /// Ansprechpartner vor Ort, z. B. „Hausmeister Krause, 0431 1“.
  final List<String> contacts;

  /// Finalisierte Rechnungen abzüglich Gutschriften, brutto.
  Money get revenue => Money.fromCents(documents
      .where((d) => !d.isDraft)
      .fold<int>(0, (sum, d) => sum + d.grossCents * revenueSignForKind(d.kind)));
}

/// Standortübersicht (Kay, 07.12.2026): Anschrift, Ansprechpartner vor
/// Ort, Belege, Projekte und Umsatz eines Standorts.
class SiteOverviewPage extends StatefulWidget {
  const SiteOverviewPage({super.key, required this.site, required this.load, this.onOpenDocument, this.onEdit});
  final SiteData site;
  final Future<SiteOverviewData> Function() load;
  final Future<void> Function(SiteDocumentRow document)? onOpenDocument;

  /// Standort bearbeiten; liefert den gespeicherten Stand.
  final Future<SiteData?> Function(SiteData site)? onEdit;

  @override
  State<SiteOverviewPage> createState() => _SiteOverviewPageState();
}

class _SiteOverviewPageState extends State<SiteOverviewPage> {
  late SiteData _site = widget.site;
  late Future<SiteOverviewData> _future = widget.load();

  void _reload() => setState(() {
        _future = widget.load();
      });

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> _edit() async {
    final result = await showDialog<SiteData>(context: context, builder: (_) => SiteFormDialog(existing: _site));
    if (result == null || !mounted) return;
    final saved = await widget.onEdit!(result);
    if (saved != null && mounted) setState(() => _site = saved);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_site.title),
        actions: [
          if (widget.onEdit != null) IconButton(tooltip: 'Standort bearbeiten', icon: const Icon(Icons.edit_outlined), onPressed: _edit),
        ],
      ),
      body: FutureBuilder<SiteOverviewData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Laden fehlgeschlagen: ${snapshot.error}'));
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (_site.addressLine != null)
                ListTile(leading: const Icon(Icons.place_outlined), title: Text(_site.addressLine!), subtitle: const Text('Anschrift')),
              if (_site.notes != null)
                ListTile(leading: const Icon(Icons.notes), title: Text(_site.notes!), subtitle: const Text('Notizen')),
              if (_site.archived) const ListTile(leading: Icon(Icons.inventory_2_outlined), title: Text('Archiviert')),
              ListTile(
                key: const Key('site-revenue'),
                leading: const Icon(Icons.euro_outlined),
                title: Text(data.revenue.toString()),
                subtitle: const Text('Umsatz: finalisierte Rechnungen abzüglich Gutschriften, brutto'),
              ),
              const SectionLabel('Ansprechpartner vor Ort'),
              if (data.contacts.isEmpty) const ListTile(title: Text('Keine hinterlegt.')),
              for (final contact in data.contacts) ListTile(leading: const Icon(Icons.person_outline), title: Text(contact)),
              const SectionLabel('Belege'),
              if (data.documents.isEmpty) const ListTile(title: Text('Noch keine Belege für diesen Standort.')),
              for (final d in data.documents)
                ListTile(
                  leading: Icon(d.isDraft ? Icons.edit_note_outlined : Icons.receipt_long_outlined),
                  title: Text('${d.kindLabel} ${d.number ?? '(Entwurf)'}'),
                  subtitle: Text(_date(d.date)),
                  trailing: Text(Money.fromCents(d.grossCents).toString()),
                  onTap: widget.onOpenDocument == null
                      ? null
                      : () async {
                          await widget.onOpenDocument!(d);
                          if (mounted) _reload();
                        },
                ),
              if (data.projects.isNotEmpty) ...[
                const SectionLabel('Projekte'),
                for (final project in data.projects) ListTile(leading: const Icon(Icons.folder_outlined), title: Text(project)),
              ],
            ],
          );
        },
      ),
    );
  }
}
