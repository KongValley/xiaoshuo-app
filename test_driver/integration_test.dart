// ignore_for_file: avoid_print
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        await writeResponseData(data);
        final lines = data?['lines'];
        if (lines is List) {
          for (final line in lines) {
            print(line);
          }
        }
      },
    );
