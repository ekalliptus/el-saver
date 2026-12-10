import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:provider/provider.dart';
import 'package:el_saver/src/core/media_query.dart';
import 'package:el_saver/src/core/utils/app_colors.dart';

import '../../../../../core/common_widgets/container_with_shadows.dart';
import '../../../../../core/common_widgets/custom_elevated_button.dart';
import '../../../../../core/services/share_intent_service.dart';
import '../../../../../core/utils/app_strings.dart';
import '../../../../../core/providers/language_provider.dart';
import '../../bloc/downloader_bloc/downloader_bloc.dart';
import 'bottom_sheet/downloader_bottom_sheet.dart';

class DownloaderScreenInputField extends StatelessWidget {
  final TextEditingController videoLinkController;
  final GlobalKey<FormState> formKey;
  const DownloaderScreenInputField({
    super.key,
    required this.videoLinkController,
    required this.formKey,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<LanguageProvider>(
      builder: (context, languageProvider, child) {
        return ContainerWithShadows(
          widthMultiplier: 0.9,
          heightMultiplier: 0.22,
          applyGradient: false,
          child: Padding(
            padding: EdgeInsets.all(context.height * 0.02),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                buildInputField(context),
                SizedBox(height: context.height * 0.02),
                Row(
                  children: [
                    Expanded(
                      flex: 9,
                      child: CustomElevatedBtn(
                        onPressed: () {
                          if (formKey.currentState!.validate()) {
                            final raw = videoLinkController.text.trim();
                            final normalized =
                                ShareIntentService.extractUrl(raw) ?? raw;
                            if (normalized != videoLinkController.text) {
                              videoLinkController.text = normalized;
                            }
                            context.read<DownloaderBloc>().add(
                                  DownloaderGetVideo(normalized),
                                );
                            openDownloadSheet(context);
                          }
                        },
                        label: AppStrings.download,
                      ),
                    ),
                    Expanded(child: Container()),
                    Expanded(
                      flex: 9,
                      child: CustomElevatedBtn(
                        onPressed: () {
                          Clipboard.getData(Clipboard.kTextPlain).then((value) {
                            final raw = value?.text?.trim() ?? "";
                            videoLinkController.text =
                                ShareIntentService.extractUrl(raw) ?? raw;
                          });
                        },
                        label: AppStrings.paste,
                      ),
                    ),
                  ],
                )
              ],
            ),
          ),
        );
      },
    );
  }

  Widget buildInputField(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Form(
      key: formKey,
      child: TextFormField(
        controller: videoLinkController,
        keyboardType: TextInputType.url,
        style: TextStyle(
          color: isDark ? AppColors.textLight : AppColors.textDark,
          fontSize: 16,
        ),
        validator: (String? value) {
          if (value == null || value.trim().isEmpty) {
            return AppStrings.videoLinkRequired;
          }
          return null;
        },
        decoration: InputDecoration(
          hintText: AppStrings.inputLinkFieldText,
          hintStyle: TextStyle(
            color: isDark
                ? AppColors.whiteWithOpacity
                : AppColors.blackWithOpacity,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10.0),
            borderSide: const BorderSide(
              width: 2.0,
              color: AppColors.primaryColor,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10.0),
            borderSide: const BorderSide(
              color: AppColors.primaryColor,
              width: 2.0,
            ),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10.0),
            borderSide: const BorderSide(
              color: AppColors.red,
            ),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10.0),
            borderSide: const BorderSide(
              color: AppColors.red,
              width: 2.0,
            ),
          ),
          fillColor: isDark ? Colors.grey[800] : Colors.white,
          filled: true,
        ),
      ),
    );
  }
}
