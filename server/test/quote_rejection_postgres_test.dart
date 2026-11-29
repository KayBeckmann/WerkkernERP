@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'quote_rejection_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Angebotsablehnung', runQuoteRejectionTests);
