// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:gg_args/gg_args.dart';
import 'package:gg_console_colors/gg_console_colors.dart';
import 'package:gg_localize_refs/src/backend/dependency_declaration.dart';
import 'package:gg_localize_refs/src/backend/languages/dart_language.dart';
import 'package:gg_localize_refs/src/backend/languages/project_language.dart';
// ignore: lines_longer_than_80_chars
import 'package:gg_localize_refs/src/backend/languages/typescript_language.dart';
import 'package:gg_localize_refs/src/backend/multi_language_graph.dart';
import 'package:gg_localize_refs/src/backend/package_json_io.dart';
import 'package:gg_localize_refs/src/backend/typescript_npm_spec.dart';
import 'package:gg_localize_refs/src/backend/utils.dart';
import 'package:gg_localize_refs/src/backend/yaml_to_string.dart';
import 'package:gg_log/gg_log.dart';
import 'package:gg_publish/gg_publish.dart';

// #############################################################################
/// Command that sets the version/spec of a dependency in pubspec.yaml
/// or package.json. Operates on the manifests in the input directory and on
/// the members of its pub workspace, such as `example/`; does not touch other
/// projects.
class SetRefVersion extends DirCommand<dynamic> {
  /// Constructor.
  SetRefVersion({required super.ggLog})
    : isOnPubDev = IsOnPubDev(ggLog: ggLog),
      super(
        name: 'set-ref-version',
        description: 'Sets the version/spec of a dependency in pubspec.yaml.',
      ) {
    argParser
      ..addOption('ref', help: 'The dependency name to change.')
      ..addOption(
        'version',
        help:
            'The new version/spec. Can be a scalar (e.g., ^1.2.3) '
            'or a YAML/JSON block.',
      );
  }

  /// Service used to check whether a dependency was published before.
  final IsOnPubDev isOnPubDev;

  // ...........................................................................
  @override
  Future<void> get({
    required Directory directory,
    GgLog? ggLog,
    String? ref,
    String? version,
  }) async {
    final String? dependencyName = ref ?? (argResults?['ref'] as String?);
    final String? newVersion = version ?? (argResults?['version'] as String?);

    if (dependencyName == null || dependencyName.isEmpty) {
      throw Exception(red('Please provide a dependency name via --ref.'));
    }
    if (newVersion == null) {
      throw Exception(red('Please provide the new version via --version.'));
    }

    try {
      // Update the dependency in EVERY manifest that declares it: both
      // manifests of a cross-language bridge and the members of the pub
      // workspace, which pub resolves together with the project.
      final declarations = await DependencyDeclaration.findAll(
        directory: directory,
        dependencyName: dependencyName,
      );
      if (declarations.isEmpty) {
        throw Exception('Dependency $dependencyName not found.');
      }

      // Compute all edits before writing the first one, so an error leaves
      // every manifest as it was.
      final edits = <File, String>{};
      for (final declaration in declarations) {
        final content = declaration.manifest.content;
        final updated = await _updatedContent(
          declaration: declaration,
          workspaceDirectory: directory,
          newVersion: newVersion,
        );
        if (updated != content) {
          edits[declaration.manifest.file] = updated;
        }
      }

      for (final MapEntry(key: file, value: content) in edits.entries) {
        file.writeAsStringSync(content);
      }
      if (edits.isEmpty) {
        ggLog?.call(yellow('No files were changed.'));
      }
    } catch (e) {
      throw Exception(red('An error occurred: $e. No files were changed.'));
    }
  }

  // ...........................................................................
  /// Returns the content of the manifest of [declaration] with the dependency
  /// set to [newVersion].
  Future<String> _updatedContent({
    required DependencyDeclaration declaration,
    required Directory workspaceDirectory,
    required String newVersion,
  }) async {
    final DependencyDeclaration(:language, :manifest, :reference) = declaration;

    // Preserve the constraint operator the dependency is currently
    // declared with (`^`, `~`, or exact) when [newVersion] is a bare
    // version number. During a publish the refs were just unlocalized
    // back to their original spec, so the user's chosen style is
    // reapplied to the bumped version. An explicit operator/range in
    // [newVersion] always wins.
    final effectiveVersion = _bumpVersionPreservingOperator(
      reference.value,
      newVersion,
    );

    final replacement = await _buildReplacement(
      language: language,
      workspaceDirectory: workspaceDirectory,
      dependencyName: reference.name,
      oldDependency: reference.value,
      newVersion: effectiveVersion,
    );

    final updated = language
        .replaceDependencyInContent(
          manifestContent: manifest.content,
          reference: reference,
          newValue: replacement,
        )
        .trim();

    return manifest.content.endsWith('\n')
        ? Utils.withTrailingNewline(updated)
        : updated;
  }

  // ...........................................................................
  /// Applies the version number of [newVersion] while keeping the operator the
  /// dependency currently uses. If [newVersion] already carries an operator or
  /// range (anything not starting with a digit) it is returned unchanged.
  /// Otherwise the leading `^`/`~` of [oldDependency] — a scalar like `~1.2.3`
  /// or a block with a `version:` field — is prepended; a bare/exact current
  /// spec yields a bare (exact) result.
  String _bumpVersionPreservingOperator(
    dynamic oldDependency,
    String newVersion,
  ) {
    final newTrimmed = newVersion.trim();
    if (!RegExp(r'^\d').hasMatch(newTrimmed)) {
      return newVersion;
    }
    final oldText = oldDependency is String
        ? oldDependency
        : yamlToString(oldDependency);
    final operator = RegExp(r'(\^|~)\s*\d').firstMatch(oldText)?.group(1) ?? '';
    return '$operator$newTrimmed';
  }

  Future<String> _buildReplacement({
    required ProjectLanguage language,
    required Directory workspaceDirectory,
    required String dependencyName,
    required dynamic oldDependency,
    required String newVersion,
  }) async {
    if (language.id == ProjectLanguageId.typescript) {
      // Private dep → git+<remote>#semver:; public dep → hosted range.
      final dependencyDirectory = await _findDependencyDirectory(
        workspaceDirectory: workspaceDirectory,
        dependencyName: dependencyName,
        language: language,
      );
      if (dependencyDirectory != null &&
          PackageJsonIo.isPrivate(dependencyDirectory)) {
        return _buildPrivateTypeScriptGitSpec(
          dependencyDirectory: dependencyDirectory,
          dependencyName: dependencyName,
          oldDependency: oldDependency,
          newVersion: newVersion,
        );
      }
      return newVersion;
    }

    final dependencyDirectory = await _findDependencyDirectory(
      workspaceDirectory: workspaceDirectory,
      dependencyName: dependencyName,
      language: language,
    );

    if (dependencyDirectory == null) {
      throw Exception(
        'Could not find local directory for dependency $dependencyName. '
        'Make sure it is part of the workspace.',
      );
    }

    final published = await isOnPubDev.get(
      directory: dependencyDirectory,
      ggLog: ggLog,
    );
    if (published) {
      return newVersion;
    }

    final gitUrl = await Utils.getGitRemoteUrl(
      dependencyDirectory,
      dependencyName,
    );
    final tagPattern = _extractTagPattern(oldDependency);
    return yamlToString(<String, dynamic>{
      'git': tagPattern == null
          ? gitUrl
          : <String, dynamic>{'url': gitUrl, 'tag_pattern': tagPattern},
      'version': newVersion,
    }).trimRight();
  }

  /// Returns the quoted `tag_pattern` of [oldDependency]'s git map, or null
  /// when the old spec has none.
  String? _extractTagPattern(dynamic oldDependency) {
    if (oldDependency is! Map) return null;
    final git = oldDependency['git'];
    if (git is! Map) return null;
    final tagPattern = git['tag_pattern'];
    if (tagPattern == null) return null;
    return '"$tagPattern"';
  }

  /// Builds `git+<remote>#semver:<range>` for a private TS dep — reuses the
  /// protocol of an existing git spec, otherwise reads the remote fresh.
  /// Bare `1.2.3` is caret-wrapped via [TypeScriptNpmSpec.toSemverRange].
  Future<String> _buildPrivateTypeScriptGitSpec({
    required Directory dependencyDirectory,
    required String dependencyName,
    required dynamic oldDependency,
    required String newVersion,
  }) async {
    final oldSpec = oldDependency?.toString().trim() ?? '';
    final String rawBase;
    if (TypeScriptNpmSpec.isGitSpec(oldSpec)) {
      rawBase = TypeScriptNpmSpec.stripFragment(oldSpec);
    } else {
      rawBase = await Utils.getGitRemoteUrl(
        dependencyDirectory,
        dependencyName,
      );
    }
    final base = TypeScriptNpmSpec.toNpmGitBase(rawBase);
    final range = TypeScriptNpmSpec.toSemverRange(newVersion) ?? newVersion;
    return TypeScriptNpmSpec.withSemverFragment(base, range);
  }

  /// Finds the local dependency directory for [dependencyName] if available,
  /// resolving it within the graph of [language] (so a bridge's TypeScript
  /// dependency is looked up among TypeScript nodes, not Dart ones).
  Future<Directory?> _findDependencyDirectory({
    required Directory workspaceDirectory,
    required String dependencyName,
    required ProjectLanguage language,
  }) async {
    try {
      final graph = MultiLanguageGraph(
        languages: <ProjectLanguage>[
          DartProjectLanguage(),
          TypeScriptProjectLanguage(),
        ],
      );
      final result = await graph.buildGraph(
        directory: workspaceDirectory,
        forLanguage: language,
      );
      final node = result.allNodes[dependencyName];
      return node?.directory;
    } catch (_) {
      return null;
    }
  }
}
