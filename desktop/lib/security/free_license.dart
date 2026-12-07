import 'license.dart';

/// True in a build made with `--dart-define=MAQAS_FREE=true`: the program then
/// starts without a license file. (`tool\build_installer.ps1 -Free` does it.)
const freeEdition = bool.fromEnvironment('MAQAS_FREE');

/// The license a free build runs on when the PC has no signed license file:
/// the offline edition, no salon name (setup asks for it), and a salon id
/// made from this PC's number, so it is the same at every start and needs no
/// extra file that could be lost.
///
/// It is NOT signed and never read from disk. A real signed `license.json`
/// still wins (see `LicenseGate`). To move such a salon to a signed license
/// later, make that license with the tenant id `free-<PC number>`
/// ([freeTenantId]): the database keeps opening.
License freeLicense(String machineId, DateTime now) => License(
  tenantId: freeTenantId(machineId),
  salonName: '',
  edition: 'offline',
  machineId: machineId,
  issued: now,
);

/// The salon id of the free build on the PC with [machineId].
String freeTenantId(String machineId) => 'free-$machineId';
