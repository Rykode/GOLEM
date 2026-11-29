import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/events.dart';
import 'app_signals.dart';

@immutable
class ApiData<T> {
  const ApiData({required this.data, this.loaded = false, this.loading = true, this.error});

  final T data;
  final bool loaded;
  final bool loading;
  final String? error;

  ApiData<T> copyWith({T? data, bool? loaded, bool? loading, String? error, bool clearError = false}) {
    return ApiData<T>(
      data: data ?? this.data,
      loaded: loaded ?? this.loaded,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ApiData<T> && other.data == data && other.loaded == loaded && other.loading == loading && other.error == error;

  @override
  int get hashCode => Object.hash(data, loaded, loading, error);
}

abstract class ApiDataNotifier<T> extends Notifier<ApiData<T>> {
  T get initial;

  bool get keepsError => false;

  /// Keep the last loaded data when a refresh fails, instead of falling back to [initial].
  bool get keepsDataOnError => false;

  Future<T> fetch();

  void setup() {}

  int _generation = 0;
  int _loadedGeneration = -1;

  @override
  ApiData<T> build() {
    setup();
    final generation = ++_generation;
    scheduleMicrotask(() {
      if (generation == _generation) {
        refresh();
      }
    });
    final previous = stateOrNull;
    return previous == null ? ApiData<T>(data: initial) : previous.copyWith(loading: true);
  }

  Future<void> refresh() async {
    final generation = _generation;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final data = await fetch();
      if (generation != _generation || !ref.mounted) return;
      _loadedGeneration = generation;
      state = ApiData<T>(data: data, loaded: true, loading: false);
    } catch (error) {
      if (generation != _generation || !ref.mounted) return;
      // A failed refresh keeps what was already loaded, so a transient error does not
      // replace a populated view with an error screen.
      // Data carried over from before a rebuild (a workspace switch) is not kept.
      final kept = keepsDataOnError && _loadedGeneration == generation ? state.data : initial;
      state = ApiData<T>(data: kept, loaded: true, loading: false, error: keepsError ? '$error' : null);
    }
  }

  void setData(T Function(T previous) update) => state = state.copyWith(data: update(state.data));
}

extension GhRefEvents on Ref {
  void listenAppEvent(AppEventKind kind, void Function(AppEvent event) handler) {
    final subscription = AppEvents.of(kind).listen(handler);
    onDispose(subscription.cancel);
  }

  void listenAppEvents(Set<AppEventKind> kinds, void Function(AppEvent event) handler) {
    final subscription = AppEvents.ofAny(kinds).listen(handler);
    onDispose(subscription.cancel);
  }

  void listenSignal(String name, void Function(AppSignal signal) handler) {
    final subscription = AppSignals.on(name).listen(handler);
    onDispose(subscription.cancel);
  }
}
