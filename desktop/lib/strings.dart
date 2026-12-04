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

  // Bookings screen (words as in the mockup)
  static const weekdays = [
    'الأحد',
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
  ];
  static const today = 'النهارده';
  static const todayComma = 'النهارده، ';
  static const tomorrow = 'بكرة';
  static const backToToday = 'ارجع للنهارده';
  static const prevDay = 'اليوم السابق';
  static const nextDay = 'اليوم التالي';
  static const clockAt = 'الساعة';
  static const bookNew = 'حجز جديد';
  static const bookChange = 'تغيير الموعد';
  static const bookOver = 'حجز زيادة';
  static const bookOverHint = 'دوس على الزبون وانقله.';
  static const bookFree = 'مكان فاضي';
  static const bookOffDay = 'إجازة';
  static const bookNow = 'دلوقتي';
  static const bookPast = 'فات';
  static const bookFull = 'كامل';
  static const bookWalkInTag = ' · بدون حجز';
  static const bookDone = 'تم';
  static const fCustomer = 'اسم الزبون';
  static const fPhone = 'التليفون';
  static const fBarber = 'الحلاق';
  static const fDay = 'اليوم';
  static const fWindow = 'الموعد';
  static const fServices = 'الخدمات';
  static const fWalkIn = 'جه من غير حجز';
  static const fBookingRef = 'رقم الحجز';
  static const fBookedBy = 'اتحجز من';
  static const bySourceBot = 'البوت';
  static const bySourceDesk = 'الصالون';
  static const save = 'احفظ';
  static const bookAnyway = 'احجز برضه';
  static const bookFullWarn = 'الموعد كامل. لو حجزت هيبقى زيادة عن العدد.';
  static const bookBarberOff =
      'الحلاق إجازة في اليوم ده. اختار يوم أو حلاق تاني.';
  static const bookBarberOffNote = 'إجازة الحلاق في اليوم ده';
  static const bookNoServices = 'ضيف خدمة من الإعدادات الأول.';
  static const bookCancel = 'الغي الحجز';
  static const bookCancelYes = 'أيوه، الغيه';
  static const bookCancelText = 'المكان هيفضى لزبون تاني.';
  static const bookCancelled = 'الحجز اتلغى';
  static const bookMoved = 'الموعد اتغير';
  static const bookSaved = 'الحجز اتسجل';
  static const bookSaveFailed = 'الحجز ماتسجلش. جرب تاني.';
  static const settingsLoadFailed = 'مقدرتش أقرأ الإعدادات.';
  static const bookNoBarbers = 'ضيف حلاق من الفريق الأول.';
  static String bookCancelTitle(String name) => 'تلغي حجز $name؟';
  static String bookCount(int n, int cap) => 'محجوز $n من $cap';
  static String bookOverLine(String barber, String window, int n, int cap) =>
      '$barber $window: $n من $cap. $bookOverHint';
  static String bookFreeN(int n) => '$n فاضي';
  static String bookOverN(int n) => 'زيادة $n';

  // Payment screen (words as in the mockup)
  static const payNewSale = 'قصة جديدة';
  static String payTitle(String name) => 'حساب $name';
  static const payAddService = 'خدمة';
  static const payAddProduct = 'منتج';
  static const payDiscount = 'خصم';
  static const payProductTag = 'منتج';
  static const payEmptyCart = 'ضيف خدمة أو منتج.';
  static String payRemove(String name) => 'شيل $name';
  static const payNeeded = 'المطلوب';
  static const payGiven = 'دفع كام';
  static const payChange = 'الباقي للعميل';
  static String payShort(String pounds) => 'ناقص $pounds $rcPound';
  static String payPounds(String pounds) => '$pounds $rcPound';
  static const payConfirm = 'تم واطبع الإيصال';
  static const payConfirmNoReceipt = 'تم من غير إيصال';
  static String payDoneNoReceipt(String number) => 'تم. إيصال $number';
  static const payPickService = 'ضيف خدمة';
  static const payPickProduct = 'ضيف منتج';
  static const payNoServices = 'مفيش خدمات. ضيف خدمة من الإعدادات.';
  static const payNoProducts = 'مفيش منتجات.';
  static const payNoBarbers = bookNoBarbers;
  static const actionDiscount = 'تعمل خصم';
  static const discountTitle = 'خصم';
  static const discountLabel = 'الخصم بالجنيه';
  static String discountRange(String max) => 'اكتب رقم من 0 إلى $max';
  static const payDiscountReset = 'الخصم اتشال عشان الفاتورة اتغيرت';
  static const payBookingClosed =
      'الحجز ده اتدفع قبل كده أو اتلغى. مش هينفع تدفعه تاني.';
  static const payNoPrice =
      'فيه خدمة ملهاش سعر. حط سعرها من الإعدادات الأول.';
  static const payLoadFailed = 'مقدرتش أفتح الحساب. جرب تاني.';
  static const payBadGiven = 'اكتب المبلغ بالأرقام';

  // Why a payment was refused
  static const payFailed = 'الدفع ماتسجلش. جرب تاني.';
  static const payEmptyCartRefused = 'ضيف خدمة أو منتج الأول.';
  static const payBadItem = 'فيه صنف في الفاتورة مش مظبوط.';
  static const payBadPrice = 'فيه سعر مش مظبوط.';
  static const payMissingBarber = 'اختار الحلاق لكل خدمة.';
  static const payBadDiscount = 'الخصم لازم يكون من 0 لحد الإجمالي.';
  static const payBadMethod = 'طريقة الدفع مش مظبوطة.';
  static const payGivenTooLow = 'المبلغ أقل من المطلوب.';

  // Receipt window
  static const rvPrint = 'اطبع';
  static const rvPrintAgain = 'اطبع تاني';
  static const rvClose = 'قفل';
  static const rvPrinting = 'بيطبع الإيصال...';
  static const rvLoadFailed = 'مقدرتش أفتح الإيصال.';
  static const payPrintFailed = 'الإيصال ماتطبعش. القصة اتحفظت.';
  static const payClockWentBack =
      'ساعة الجهاز رجعت لورا. اظبط الساعة عشان الوقت يطلع صح.';
}
