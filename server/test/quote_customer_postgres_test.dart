@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'quote_customer_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Angebotskunde', runQuoteCustomerTests);
