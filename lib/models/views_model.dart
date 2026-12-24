// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:fladder/models/view_model.dart';

class ViewsModel {
  final bool loading;

  /// The last try to load them didn't reach the server.
  final bool failed;
  final List<ViewModel> views;
  final List<ViewModel> dashboardViews;
  ViewsModel({
    this.loading = false,
    this.failed = false,
    this.views = const [],
    this.dashboardViews = const [],
  });

  ViewsModel copyWith({
    bool? loading,
    bool? failed,
    List<ViewModel>? views,
    List<ViewModel>? dashboardViews,
  }) {
    return ViewsModel(
        loading: loading ?? this.loading,
        failed: failed ?? this.failed,
        views: views ?? this.views,
        dashboardViews: dashboardViews ?? this.dashboardViews);
  }
}
