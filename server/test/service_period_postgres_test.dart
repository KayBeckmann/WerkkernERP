@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'service_period_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Leistungszeitraum', runServicePeriodTests);
