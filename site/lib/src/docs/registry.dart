/// The doc pages: the repository's Markdown files, copied into the site's
/// assets by `tool/sync.sh`.
library;

class DocPage {
  const DocPage(this.slug, this.title, this.section, this.repoPath);
  final String slug, title, section;

  /// Where the file lives in the repository (links between docs are
  /// resolved against it).
  final String repoPath;

  String get asset => 'assets/docs/${repoPath.split('/').last}';
}

const List<DocPage> kDocs = <DocPage>[
  DocPage('getting-started', 'Getting started', 'Start', 'docs/GETTING_STARTED.md'),
  DocPage('overview', 'Overview & guide', 'Start', 'README.md'),
  DocPage('rendering', 'Rendering', 'Guides', 'docs/RENDERING.md'),
  DocPage('modeling', 'Modelling in code', 'Guides', 'docs/MODELING.md'),
  DocPage('physics', 'Physics', 'Guides', 'docs/PHYSICS.md'),
  DocPage('assets', 'glTF & assets', 'Guides', 'docs/ASSETS.md'),
  DocPage('multiplayer', 'Multiplayer', 'Guides', 'docs/MULTIPLAYER.md'),
  DocPage('protocol', 'Server protocol', 'Guides', 'docs/PROTOCOL.md'),
  DocPage('status', 'Status & roadmap', 'Reference', 'docs/STATUS.md'),
  DocPage('changelog', 'Changelog', 'Reference', 'CHANGELOG.md'),
];

DocPage? docBySlug(String slug) {
  for (final d in kDocs) {
    if (d.slug == slug) return d;
  }
  return null;
}

DocPage? docByRepoPath(String path) {
  for (final d in kDocs) {
    if (d.repoPath == path) return d;
  }
  return null;
}

/// [link] as written in the file at [from], resolved to a repository path
/// ('../lib/src/physics.dart' from 'docs/PHYSICS.md' is
/// 'lib/src/physics.dart').
String resolveRepoPath(String from, String link) {
  final parts = from.split('/')..removeLast();
  for (final p in link.split('/')) {
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (p != '.' && p.isNotEmpty) {
      parts.add(p);
    }
  }
  return parts.join('/');
}
