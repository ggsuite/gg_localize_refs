// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:gg_args/gg_args.dart';
import 'package:gg_console_colors/gg_console_colors.dart';
import 'package:gg_localize_refs/src/backend/dependency_declaration.dart';
import 'package:gg_log/gg_log.dart';

// #############################################################################
/// Command that reads the current version/spec of a dependency from
/// pubspec.yaml or package.json, falling back to the members of the pub
/// workspace, such as `example/`.
class GetRefVersion extends DirCommand<dynamic> {
  /// Constructor.
  GetRefVersion({required super.ggLog})
    : super(
        name: 'get-ref-version',
        description:
            'Reads the current version/spec of a dependency from pubspec.yaml.',
      ) {
    argParser.addOption('ref', help: 'The dependency name to read.');
  }

  // ...........................................................................
  @override
  Future<String?> get({
    required Directory directory,
    GgLog? ggLog,
    String? ref,
  }) async {
    ggLog?.call('Running get-ref-version in ${directory.path}');

    final String? dependencyName = ref ?? (argResults?['ref'] as String?);
    if (dependencyName == null || dependencyName.isEmpty) {
      throw Exception(red('Please provide a dependency name via --ref.'));
    }

    try {
      // Look the dependency up in EVERY manifest SetRefVersion updates: both
      // manifests of a cross-language hybrid, then the members of the pub
      // workspace. A dependency only `example/` declares is found there.
      final declaration = (await DependencyDeclaration.findAll(
        directory: directory,
        dependencyName: dependencyName,
      )).firstOrNull;

      if (declaration != null) {
        final result = declaration.language.stringifyDependencyForReading(
          declaration.reference.value,
        );
        ggLog?.call(result);
        return result;
      }

      ggLog?.call(yellow('Dependency $dependencyName not found.'));
      return null;
    } catch (e) {
      throw Exception(red('An error occurred: $e'));
    }
  }
}
