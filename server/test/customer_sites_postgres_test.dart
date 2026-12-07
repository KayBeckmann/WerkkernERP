@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'customer_sites_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Standorte', runCustomerSiteTests);
