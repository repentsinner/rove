import 'package:integration_test/integration_test_driver.dart';

/// Host side of `flutter drive` for the tests in integration_test/. Writes
/// each run's report data to build/integration_response_data.json.
Future<void> main() => integrationDriver();
