@Tags(['postgres'])
library;

import 'package:test/test.dart';

import 'parity_validation_test.dart';
import 'support/module_harness.dart';

void main() => runOnPostgres('Postgres-Paritätsprüfungen', runParityValidationTests);
