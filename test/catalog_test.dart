import 'package:flutter_test/flutter_test.dart';
import 'package:roamforge/core/catalog/builtin_models.dart';
import 'package:roamforge/core/models/catalog_model.dart';
import 'package:roamforge/slicer/stl_parser.dart';

void main() {
  test('sanitizeCatalogText removes HTML, emojis, and special chars and caps length', () {
    final cleaned = sanitizeCatalogText(
      '<b>Benchÿ 🚀 Test!!!</b> @#\$% 1234567890   extra words here',
      maxLength: 24,
    );
    expect(cleaned.contains('<'), isFalse);
    expect(cleaned.contains('🚀'), isFalse);
    expect(cleaned.contains('!'), isFalse);
    expect(cleaned.contains('@'), isFalse);
    expect(cleaned.length <= 24, isTrue);
    expect(cleaned.endsWith('...'), isTrue);
  });

  test('BuiltinModels load valid binary STLs parsed by StlParser', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final item in BuiltinModels.items) {
      final bytes = await BuiltinModels.loadStl(item.id);
      expect(bytes, isNotNull, reason: item.id);
      expect(bytes!.length, greaterThan(84), reason: item.id);
      final mesh = StlParser.parse(bytes, name: item.fileName);
      expect(mesh.triangles.isNotEmpty, isTrue, reason: item.id);
    }
  });
}
