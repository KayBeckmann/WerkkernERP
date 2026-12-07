// ignore_for_file: experimental_member_use
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';
import 'package:xml/xml.dart';
import 'package:xml/xpath.dart';

/// Abweichende Rechnungsanschrift und Standorte (Kay, 07.12.2026).
void main() {
  group('Rechnungsanschrift', () {
    test('erst vollständig mit Straße, PLZ und Ort', () {
      expect(billingAddressFromFields(street: 'Postfach 12', city: 'Kiel'), isNull);
      final a = billingAddressFromFields(
        recipient: ' Buchhaltung ',
        street: 'Postfach 12',
        postalCode: '24103',
        city: 'Kiel',
        countryCode: 'de',
      )!;
      expect(a.additionalLine, 'Buchhaltung');
      expect(a.countryCode, 'DE');
      expect(a.display, 'Buchhaltung\nPostfach 12\n24103 Kiel');
    });

    test('automatisch: Rechnungsdokumente an die Rechnungsanschrift, Angebote an die Hauptanschrift', () {
      for (final kind in ['invoice', 'proforma', 'creditNote']) {
        expect(usesBillingAddress(kind: kind, hasBillingAddress: true), isTrue, reason: kind);
      }
      for (final kind in ['quote', 'order', 'deliveryNote']) {
        expect(usesBillingAddress(kind: kind, hasBillingAddress: true), isFalse, reason: kind);
      }
      expect(usesBillingAddress(kind: 'invoice', hasBillingAddress: false), isFalse);
    });

    test('je Beleg umschaltbar', () {
      expect(usesBillingAddress(kind: 'invoice', choice: 'main', hasBillingAddress: true), isFalse);
      expect(usesBillingAddress(kind: 'quote', choice: 'billing', hasBillingAddress: true), isTrue);
      expect(usesBillingAddress(kind: 'quote', choice: 'billing', hasBillingAddress: false), isFalse);
      expect(DocumentAddressChoice.parse('quatsch'), DocumentAddressChoice.auto);
      expect(DocumentAddressChoice.auto.stored, isNull);
    });
  });

  group('Standort-Schnappschuss', () {
    test('Zeile mit Nummer, Anschrift und Bereich', () {
      final s = siteSnapshotFrom(
        name: 'Niederlassung Kiel',
        reference: '4711',
        street: 'Hauptstr. 5',
        postalCode: '24103',
        city: 'Kiel',
        detail: 'Halle 4',
        contactName: 'Max Muster',
        contactPhone: '0431 1',
      )!;
      expect(s.line, 'Niederlassung Kiel (Nr. 4711) · Hauptstr. 5, 24103 Kiel · Halle 4');
      expect(s.contactLine, 'Max Muster, 0431 1');
      expect(SiteSnapshot.decode(s.encode())!.line, s.line);
    });

    test('ohne Anschrift und ohne Standort', () {
      expect(siteSnapshotFrom(name: 'Baustelle Nord')!.line, 'Baustelle Nord');
      expect(siteSnapshotFrom(), isNull);
      expect(siteSnapshotFrom(detail: 'Whg. 3')!.line, 'Whg. 3');
      expect(SiteSnapshot.decode('kaputt'), isNull);
      expect(SiteSnapshot.decode(null), isNull);
    });

    test('Ansprechpartner nur auf Auftrag und Lieferschein', () {
      expect(siteContactDocumentKinds, {'order', 'deliveryNote'});
    });

    test('Suche über Name, Nummer und Anschrift', () {
      expect(siteMatches('hauptstr', street: 'Hauptstr. 5'), isTrue);
      expect(siteMatches('4711', name: 'Kiel', reference: '4711'), isTrue);
      expect(siteMatches('lübeck', name: 'Kiel', city: 'Kiel'), isFalse);
    });
  });

  group('E-Rechnung', () {
    EInvoiceData data({EInvoiceShipTo? shipTo, PostalAddress? buyerAddress}) => EInvoiceData(
          profile: EInvoiceProfile.zugferdEn16931,
          kind: 'invoice',
          number: 'R-26001',
          issueDate: DateTime(2026, 12, 7),
          serviceDate: DateTime(2026, 12, 1),
          seller: const EInvoiceParty(
            name: 'Elektro Beckmann',
            address: PostalAddress(street: 'Musterstraße 1', postalCode: '23966', city: 'Wismar'),
            vatId: 'DE123456789',
          ),
          buyer: EInvoiceParty(
            name: 'Vermietung Muster GmbH',
            address: buyerAddress ?? const PostalAddress(street: 'Am Markt 1', postalCode: '23966', city: 'Wismar'),
          ),
          shipTo: shipTo,
          lines: [
            EInvoiceLine(description: 'Prüfung', quantity: Decimal.one, unitPriceCents: 10000, vatRatePercent: 19),
          ],
        );

    test('Standort als Lieferanschrift (BG-13/BG-15) vor dem Leistungsdatum', () {
      final site = siteSnapshotFrom(
        name: 'MFH Hauptstraße 5',
        reference: 'O-12',
        street: 'Hauptstraße 5',
        postalCode: '24103',
        city: 'Kiel',
        detail: 'Whg. 3',
      )!;
      final xml = XmlDocument.parse(buildEInvoiceXml(data(shipTo: site.shipTo)));
      final delivery = xml.xpath('//ram:ApplicableHeaderTradeDelivery').single;
      final shipTo = delivery.childElements.first;
      expect(shipTo.name.qualified, 'ram:ShipToTradeParty');
      expect(shipTo.getElement('ram:ID')!.innerText, 'O-12');
      expect(shipTo.getElement('ram:Name')!.innerText, 'MFH Hauptstraße 5, Whg. 3');
      final address = shipTo.getElement('ram:PostalTradeAddress')!;
      expect(address.getElement('ram:LineOne')!.innerText, 'Hauptstraße 5');
      expect(address.getElement('ram:CountryID')!.innerText, 'DE');
      expect(delivery.childElements.last.name.qualified, 'ram:ActualDeliverySupplyChainEvent');
    });

    test('ohne Standort keine Lieferanschrift', () {
      final xml = XmlDocument.parse(buildEInvoiceXml(data()));
      expect(xml.xpath('//ram:ShipToTradeParty'), isEmpty);
    });

    test('Empfängerzeile der Rechnungsanschrift als LineTwo', () {
      final xml = XmlDocument.parse(buildEInvoiceXml(data(
        buyerAddress: billingAddressFromFields(
          recipient: 'c/o Hausverwaltung Nord',
          street: 'Postfach 12',
          postalCode: '24103',
          city: 'Kiel',
        ),
      )));
      final address = xml.xpath('//ram:BuyerTradeParty/ram:PostalTradeAddress').single;
      expect(address.getElement('ram:LineOne')!.innerText, 'Postfach 12');
      expect(address.getElement('ram:LineTwo')!.innerText, 'c/o Hausverwaltung Nord');
      expect(xml.xpath('//ram:BuyerTradeParty/ram:Name').single.innerText, 'Vermietung Muster GmbH');
    });

    test('Schnappschuss mit Lieferanschrift übersteht JSON', () {
      final snapshot = EInvoiceSnapshot(
        seller: const EInvoiceParty(name: 'A'),
        buyer: const EInvoiceParty(name: 'B', address: PostalAddress(additionalLine: 'Buchhaltung')),
        shipTo: siteSnapshotFrom(name: 'Werk 2', reference: '7')!.shipTo,
      );
      final back = EInvoiceSnapshot.fromJson(snapshot.toJson());
      expect(back.shipTo!.name, 'Werk 2');
      expect(back.shipTo!.locationId, '7');
      expect(back.buyer.address.additionalLine, 'Buchhaltung');
      expect(EInvoiceSnapshot.fromJson(const EInvoiceSnapshot(seller: EInvoiceParty(name: 'A'), buyer: EInvoiceParty(name: 'B')).toJson()).shipTo, isNull);
    });
  });
}
