import 'package:flutter/material.dart';
import 'package:bloc/bloc.dart';
import 'package:el_saver/src/core/services/app_settings_service.dart';
import 'package:flutter/services.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/bloc/theme_bloc/theme_event.dart';

import '../../../../../core/utils/app_colors.dart';
import '../../../../../core/utils/font_manager.dart';
import '../../../../../core/utils/styles_manager.dart';

part 'theme_state.dart';

class ThemeBloc extends Bloc<ThemeEvent, ThemeState> {
  ThemeBloc()
      : super(
          AppSettingsService.instance.isDarkTheme
              ? ThemeState.darkTheme
              : ThemeState.lightTheme,
        ) {
    on<ThemeEventChange>((event, emit) {
      switch (event.currentTheme) {
        case ThemeEventType.toggleDark:
          AppSettingsService.instance.setDarkTheme(true);
          emit(ThemeState.darkTheme);
          break;
        case ThemeEventType.toggleLight:
          AppSettingsService.instance.setDarkTheme(false);
          emit(ThemeState.lightTheme);
          break;
      }
    });
  }
}
