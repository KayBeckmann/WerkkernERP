@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'company_address_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Firmenanschrift', runCompanyAddressTests);
