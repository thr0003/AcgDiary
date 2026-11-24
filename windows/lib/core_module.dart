import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/collect/collect_controller.dart';
import 'package:acg_diary/repositories/collect_crud_repository.dart';
import 'package:acg_diary/repositories/collect_repository.dart';
import 'package:acg_diary/repositories/search_history_repository.dart';

/// Root-owned application data and cross-feature coordinators.
///
/// This module intentionally has no path, so its registrations live for the
/// whole application. Page and feature-local state belongs in route `provide`
/// callbacks or path-bearing modules instead.
final coreModule = createModule(
  register: (c) {
    c
      // Repository layer.
      ..addSingleton<ICollectRepository>(CollectRepository.new)
      ..addSingleton<ISearchHistoryRepository>(SearchHistoryRepository.new)
      ..addSingleton<ICollectCrudRepository>(CollectCrudRepository.new)
      // Cross-feature state and coordinators.
      ..addSingleton<CollectController>(CollectController.new);
  },
);
