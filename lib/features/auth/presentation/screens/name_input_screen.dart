import 'package:sayso_app/components/user_avatar.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../services/api/api_service.dart';
import '../../../../services/media/photo_compression.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../shared/widgets/custom_photo_picker_sheet.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';

class NameInputScreen extends StatefulWidget {
  final String target;
  final String username;

  const NameInputScreen({
    super.key,
    this.target = '',
    this.username = '',
  });

  @override
  State<NameInputScreen> createState() => _NameInputScreenState();
}

class _NameInputScreenState extends State<NameInputScreen> {
  final _nameController = TextEditingController();
  final _focusNode = FocusNode();
  bool _saving = false;
  String _name = '';
  File? _avatarFile;
  String? _avatarBase64;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onNameChanged);
  }

  void _onNameChanged() {
    if (mounted) {
      setState(() {
        _name = _nameController.text.trim();
      });
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _nameController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String get _fallbackUsername {
    if (widget.username.isNotEmpty) return widget.username;
    try {
      return (StorageService.userPrefsBox.get('user_handle', defaultValue: '')
              as String)
          .trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> _pickOptionalAvatar() async {
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    if (!mounted) return;

    try {
      final file = await CustomPhotoPickerSheet.show(
        context,
        enableCrop: true,
        cropStyle: CropStyle.circle,
        title: 'Choose profile photo',
      );
      if (file == null || !mounted) return;
      final raw = await file.readAsBytes();
      final compressed = await compressProfilePhoto(raw);
      if (!mounted) return;
      setState(() {
        _avatarFile = file;
        _avatarBase64 = 'data:image/jpeg;base64,${base64Encode(compressed)}';
      });
    } catch (_) {}
  }

  Future<void> _onContinue() async {
    if (_saving || _name.isEmpty) return;
    setState(() => _saving = true);

    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod('TextInput.hide');

    final resolvedName = _name.isNotEmpty ? _name : _fallbackUsername;
    final avatarDataUri = _avatarBase64;

    try {
      if (resolvedName.isNotEmpty) {
        await StorageService.userPrefsBox.put('user_name', resolvedName);
      }
      if (avatarDataUri != null && avatarDataUri.isNotEmpty) {
        await StorageService.userPrefsBox.put('user_avatar', avatarDataUri);
      }
      final body = <String, dynamic>{};
      if (resolvedName.isNotEmpty) body['name'] = resolvedName;
      if (avatarDataUri != null && avatarDataUri.isNotEmpty) {
        body['avatar_base64'] = avatarDataUri;
      }
      if (body.isNotEmpty) {
        await ApiService.post('/users/profile', body: body);
      }
    } catch (_) {
      // Non-fatal: user can update profile anytime in Settings.
    }

    if (!mounted) return;
    setState(() => _saving = false);
    context.go('/notifications');
  }

  @override
  Widget build(BuildContext context) {
    final canContinue = _name.isNotEmpty && !_saving;

    return AuthScaffold(
      title: 'Your profile',
      subtitle: 'Enter your name and optionally add a profile photo.',
      showBack: false,
      canPop: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 88),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
          const SizedBox(height: 8),
          TextField(
            controller: _nameController,
            focusNode: _focusNode,
            autofocus: false,
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              LengthLimitingTextInputFormatter(35),
            ],
            onSubmitted: (_) {
              if (canContinue) _onContinue();
            },
            style: const TextStyle(
              fontSize: 24.0,
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
            cursorColor: const Color(0xFF007AFF),
            cursorWidth: 2.2,
            cursorHeight: 28,
            decoration: const InputDecoration(
              filled: false,
              fillColor: Colors.transparent,
              hintText: 'Your name',
              hintStyle: TextStyle(
                fontSize: 24.0,
                color: Color(0xFF48484A),
                fontWeight: FontWeight.w400,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          const SizedBox(height: 32),
          Center(
            child: GestureDetector(
              onTap: _saving ? null : _pickOptionalAvatar,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 104,
                    height: 104,
                    decoration: const BoxDecoration(
                      color: Color(0xFF1C1C1E),
                      shape: BoxShape.circle,
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: _avatarFile != null
                        ? Image.file(
                            _avatarFile!,
                            width: 104,
                            height: 104,
                            fit: BoxFit.cover,
                            cacheWidth: 256,
                          )
                        : UserAvatar(
                            identity: StorageService.historyOwner,
                            name: _name.isEmpty ? _fallbackUsername : _name,
                            imageUrl: '',
                            size: 104,
                          ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2C2C2E),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black, width: 2.5),
                      ),
                      child: const Icon(
                        LucideIcons.camera,
                        color: Colors.white,
                        size: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: GestureDetector(
              onTap: _saving ? null : _pickOptionalAvatar,
              child: Text(
                _avatarFile != null ? 'Change photo' : 'Add photo (optional)',
                style: const TextStyle(
                  color: Color(0xFF007AFF),
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 20,
            child: AuthPrimaryButton(
              label: 'Continue',
              isLoading: _saving,
              onPressed: canContinue ? _onContinue : null,
            ),
          ),
        ],
      ),
    );
  }
}
