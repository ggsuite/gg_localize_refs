// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:gg_localize_refs/src/backend/dependency_declaration.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers.dart';

void main() {
  late Directory projectDir;

  setUp(() {
    projectDir = createTempDir('dependency_declaration', 'app');
  });

  tearDown(() {
    deleteDirs(<Directory>[projectDir.parent]);
  });

  /// Writes [content] to [relative] below [projectDir].
  void write(String relative, String content) {
    File(p.joinAll(<String>[projectDir.path, ...relative.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  /// The manifests that declare dep, relative to [projectDir], with the
  /// declared values.
  Future<List<(String, Object?)>> declarations() async => [
    for (final declaration in await DependencyDeclaration.findAll(
      directory: projectDir,
      dependencyName: 'dep',
    ))
      (
        p.posix.joinAll(
          p.split(
            p.relative(declaration.manifest.file.path, from: projectDir.path),
          ),
        ),
        declaration.reference.value,
      ),
  ];

  group('DependencyDeclaration', () {
    group('findAll()', () {
      test('lists the manifests of the project, then its members', () async {
        write(
          'pubspec.yaml',
          'name: app\nworkspace:\n  - example\n'
              'dependencies:\n  dep: ^3.0.0\n',
        );
        write('package.json', '{"name":"app","dependencies":{"dep":"~3.0.0"}}');
        write(
          'example/pubspec.yaml',
          'name: app_example\ndev_dependencies:\n  dep: 3.0.0\n',
        );

        expect(await declarations(), <(String, Object?)>[
          ('pubspec.yaml', '^3.0.0'),
          ('package.json', '~3.0.0'),
          ('example/pubspec.yaml', '3.0.0'),
        ]);
      });

      test('leaves out members that name no version', () async {
        write('pubspec.yaml', 'name: app\nworkspace:\n  - packages/*\n');
        write('packages/a/pubspec.yaml', 'name: a\n');
        write(
          'packages/b/pubspec.yaml',
          'name: b\ndependencies:\n  dep: any\n',
        );
        write('packages/c/pubspec.yaml', 'name: c\ndependencies:\n  dep:\n');
        write(
          'packages/d/pubspec.yaml',
          'name: d\ndependencies:\n  dep:\n    path: ../dep\n',
        );
        write(
          'packages/e/pubspec.yaml',
          'name: e\ndependencies:\n  dep:\n    sdk: flutter\n',
        );

        expect(await declarations(), isEmpty);
      });

      test('throws when there is no manifest', () async {
        await expectLater(declarations(), throwsA(isA<Exception>()));
      });
    });
  });
}
