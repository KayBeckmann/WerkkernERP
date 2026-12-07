@Tags(['postgres'])
library;

import 'package:test/test.dart';
import 'packaging_unit_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Packungseinheit', runPackagingUnitTests);
