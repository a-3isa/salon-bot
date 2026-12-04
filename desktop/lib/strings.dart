/// Every Arabic text of the app lives here. Later tasks add to it.
abstract final class S {
  // App
  static const appName = 'صالون';

  // Booking windows
  static const windowFrom = 'من';
  static const windowTo = 'إلى';

  // Receipt
  static const rcNumber = 'إيصال رقم';
  static const rcReplaces = 'بدل إيصال';
  static const rcDate = 'التاريخ';
  static const rcCustomer = 'العميل';
  static const rcBooking = 'رقم الحجز';
  static const rcDiscount = 'الخصم';
  static const rcTotal = 'الإجمالي';
  static const rcPaid = 'المدفوع';
  static const rcChange = 'الباقي';
  static const rcOwed = 'لسه عليه';
  static const rcPound = 'جنيه';
  static const rcWelcome = 'نورتنا';
  static const rcWelcomeTo = 'نورتنا يا';
  static const rcWalkIn = 'زبون';
  static const am = 'ص';
  static const pm = 'م';
  static const months = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  // Booking errors
  static const bookNeedName = 'اكتب اسم العميل';
  static const bookNeedService = 'اختار خدمة واحدة على الأقل';
  static const bookBadDate = 'التاريخ ده خارج أيام الحجز';
  static const bookBadWindow = 'الموعد ده مش موجود';
  static const bookBadBarber = 'الحلاق ده مش موجود';
  static const bookBadService = 'خدمة مش موجودة';
  static const bookNotFound = 'الحجز ده مش موجود';
  static const bookNotOpen = 'الحجز ده اتقفل أو اتلغى';

  // Payment methods (words as in the mockup)
  static const methodCash = 'كاش';
  static const methodCard = 'فيزا';
  static const methodInstapay = 'إنستاباي';
  static const methodWallet = 'محفظة';

  // Print test page
  static const printTestTitle = 'تجربة الطباعة';
  static const printer = 'الطابعة';
  static const refresh = 'تحديث';
  static const noPrinters = 'مفيش طابعات متوصلة';
  static const printTestButton = 'اطبع إيصال تجريبي';
  static const printOk = 'تمت الطباعة';
  static const printNoPrinter = 'الطابعة مش موجودة';
  static const printFailed = 'الطباعة فشلت';

  // Sample receipt (print test only)
  static const sampleSalon = 'صالون النخبة';
  static const sampleCustomer = 'محمد أحمد';
  static const sampleService1 = 'قص شعر';
  static const sampleService2 = 'حلاقة دقن';
  static const sampleBarber = 'أحمد';
  static const sampleProduct = 'شامبو';
  static const sampleMethod = 'كاش';

  // Shell
  static const tabBookings = 'الحجوزات';
  static const tabCuts = 'القصات';
  static const tabTeam = 'الفريق';
  static const tabMoney = 'الحسابات';
  static const settings = 'الإعدادات';
  static const comingSoon = 'الشاشة دي جاية قريب';
  static const startFailed = 'البرنامج مقدرش يفتح';
  static const startFailedHint =
      'اقفل البرنامج وافتحه تاني. لو المشكلة فضلت كلم الدعم.';

  // Password dialog
  static const adminTitle = 'كلمة سر المدير';
  static const adminPasswordLabel = 'كلمة السر';
  static const adminContinue = 'كمّل';
  static const back = 'رجوع';
  static const adminError = 'حصل خطأ. جرب تاني.';
  static const actionOpenCuts = 'تفتح القصات';
  static const actionOpenSettings = 'تفتح الإعدادات';
  static String adminWhy(String action) => 'عشان $action.';
  static String adminWrong(int left) => 'كلمة السر غلط. فاضل ${_tries(left)}.';
  static String adminLocked(int minutes) =>
      'مقفول. جرب بعد ${_minutes(minutes)}.';

  static String _tries(int n) => switch (n) {
    1 => 'محاولة واحدة',
    2 => 'محاولتين',
    _ => '$n محاولات',
  };

  static String _minutes(int n) => switch (n) {
    1 => 'دقيقة',
    2 => 'دقيقتين',
    _ => '$n دقايق',
  };

  // Default services (spec section 10), in this order
  static const defaultServices = <String>[
    'قص الشعر',
    'قص اللحية',
    'خيط wax',
    'بخار',
    'تنظيف البشرة',
    'ماسك',
    'سشوار',
    'ماسك للشعر',
  ];
}
