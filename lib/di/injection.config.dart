// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format width=80

// **************************************************************************
// InjectableConfigGenerator
// **************************************************************************

// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'package:get_it/get_it.dart' as _i174;
import 'package:injectable/injectable.dart' as _i526;
import 'package:rove_application/rove_application.dart' as _i727;
import 'package:rove_infrastructure/rove_infrastructure.dart' as _i225;
import 'package:rove_presentation/rove_presentation.dart' as _i82;

extension GetItInjectableX on _i174.GetIt {
  // initializes the registration of main-scope dependencies inside of GetIt
  Future<_i174.GetIt> init({
    String? environment,
    _i526.EnvironmentFilter? environmentFilter,
  }) async {
    final gh = _i526.GetItHelper(this, environment, environmentFilter);
    await _i225.RoveInfrastructurePackageModule().init(gh);
    await _i727.RoveApplicationPackageModule().init(gh);
    await _i82.RovePresentationPackageModule().init(gh);
    return this;
  }
}
