@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'customer_hourly_rates_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Kundenstundensätze', runCustomerHourlyRateTests);
