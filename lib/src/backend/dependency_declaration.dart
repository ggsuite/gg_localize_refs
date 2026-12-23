// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:gg_localize_refs/src/backend/languages/dart_language.dart';
import 'package:gg_localize_refs/src/backend/languages/project_language.dart';
// ignore: lines_longer_than_80_chars
import 'package:gg_localize_refs/src/backend/languages/typescript_language.dart';
import 'package:gg_localize_refs/src/backend/pub_workspace_io.dart';
import 'package:gg_localize_refs/src/backend/utils.dart';

// #############################################################################
/// A place where a project declares a dependency: the manifest and the
/// reference in it.
class DependencyDeclaration {
  /// Constructor.
  const DependencyDeclaration({
    required this.language,
    required this.manifest,
    required this.reference,
  });

  /// The language of [manifest].
  final ProjectLanguage language;

  /// The manifest that declares the dependency.
  final ProjectManifest manifest;

  /// The declared dependency.
  final DependencyReference reference;

  // ...........................................................................
  /// Returns every declaration of [dependencyName] in the project at
  /// [directory].
  ///
  /// The manifests of the project itself come first: a cross-language hybrid
  /// carries both a `pubspec.yaml` and a `package.json`. The members of its
  /// pub workspace follow. Pub resolves them together with the project, so
  /// their constraints have to agree with the one of the project.
  ///
  /// A member that names no version of its own is left out, see
  /// [_carriesVersion].
  ///
  /// Throws when [directory] holds no manifest.
  static Future<List<DependencyDeclaration>> findAll({
    required Directory directory,
    required String dependencyName,
  }) async {
    final languages = <ProjectLanguage>[
      DartProjectLanguage(),
      TypeScriptProjectLanguage(),
    ].where((l) => l.isProjectRoot(directory)).toList();

    if (languages.isEmpty) {
      // Reproduce the original "manifest not found" error.
      Utils.findLanguage(directory);
    }

    final dart = DartProjectLanguage();
    return <DependencyDeclaration>[
      for (final language in languages)
        ...await _find(language, directory, dependencyName),
      if (dart.isProjectRoot(directory))
        for (final member in const PubWorkspaceIo().members(directory))
          ...(await _find(
            dart,
            member,
            dependencyName,
          )).where((d) => _carriesVersion(d.reference.value)),
    ];
  }

  // ######################
  // Private
  // ######################

  // ...........................................................................
  /// Returns the declaration of [dependencyName] in the [language] manifest of
  /// [directory], or an empty list when it does not declare it.
  static Future<List<DependencyDeclaration>> _find(
    ProjectLanguage language,
    Directory directory,
    String dependencyName,
  ) async {
    final manifest = await language.readManifest(directory);
    final reference = language.findDependency(manifest.parsed, dependencyName);
    return <DependencyDeclaration>[
      if (reference != null)
        DependencyDeclaration(
          language: language,
          manifest: manifest,
          reference: reference,
        ),
    ];
  }

  // ...........................................................................
  /// Returns whether the [spec] of a workspace member names a version or a git
  /// ref, which has to follow a new version of the dependency.
  ///
  /// `any` and an empty spec take whatever the project resolves, and a `path`
  /// or `sdk` dependency - such as the one of an `example/` on the package it
  /// belongs to - has no version at all.
  static bool _carriesVersion(dynamic spec) {
    if (spec is Map) {
      return !spec.containsKey('path') && !spec.containsKey('sdk');
    }
    return spec != null && spec != 'any';
  }
}
