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

  // Cuts screen (words as in the mockup)
  static const ctSearchLabel = 'بحث';
  static const ctSearchHint = 'زبون أو رقم إيصال';
  static const ctPeriod = 'المدة';
  static const ctYesterday = 'امبارح';
  static const ctWeek = 'آخر 7 أيام';
  static const ctMonth = 'الشهر ده';
  static const ctRange = 'من يوم ليوم';
  static const ctAll = 'كله';
  static const ctFrom = 'من';
  static const ctTo = 'إلى';
  static const ctAny = 'الكل';
  static const ctService = 'الخدمة';
  static const ctMethod = 'الدفع';
  static const ctPrice = 'السعر';
  static const ctStatus = 'الحالة';
  static const ctPriceUnder80 = 'أقل من 80';
  static const ctPrice80to120 = '80 إلى 120';
  static const ctPriceOver120 = 'أكتر من 120';
  static const stOk = 'سليمة';
  static const stEdited = 'اتعدلت';
  static const stCancelled = 'اتلغت';
  static const ctClear = 'امسح الفلاتر';
  static const ctColDate = 'التاريخ';
  static const ctColTime = 'الساعة';
  static const ctColCustomer = 'الزبون';
  static const ctColBarber = 'الحلاق';
  static const ctColService = 'الخدمة';
  static const ctColPrice = 'السعر';
  static const ctColShare = 'نصيبه';
  static const ctColMethod = 'الدفع';
  static const ctColReceipt = 'إيصال';
  static const ctEdit = 'عدّل';
  static const ctEmpty = 'مفيش قصات بالفلاتر دي. امسح الفلاتر وجرب تاني.';
  static const ctLoadFailed = 'مقدرتش أفتح القصات. جرب تاني.';
  static const ctTotalCuts = 'القصات';
  static const ctTotalIncome = 'الدخل قبل الخصم';
  static const ctTotalShares = 'نصيب الحلاقين';
  static const ctTotalSalon = 'للصالون قبل الخصم';
  static const ctBadDay = 'اكتب اليوم كده: 2026-12-04';

  // Edit a cut
  static String ceTitle(String name) => 'تعديل قصة $name';
  static const ceCustomer = 'الزبون';
  static const ceBarber = 'الحلاق';
  static const ceService = 'الخدمة';
  static const cePrice = 'السعر';
  static const ceDate = 'التاريخ (سنة-شهر-يوم)';
  static const ceTime = 'الساعة';
  static const cePay = 'الدفع';
  static const ceReason = 'سبب التعديل أو الإلغاء (لازم)';
  static const ceReasonHint = 'مثال: اتسجلت على عمر بالغلط';
  static const ceSave = 'احفظ التعديل';
  static const ceSavePrint = 'احفظ واطبع إيصال جديد';
  static const ceCancel = 'الغي القصة';
  static const ceViewReceipt = 'شوف الإيصال';
  static const ceCancelledNote = 'القصة دي اتلغت. تقدر تشوفها بس.';
  static const ceWhat = 'إيه اللي هيتغير';
  static const ceNothing = 'لسه ماغيرتش حاجة.';
  static const ceHistory = 'سجل القصة';
  static const ceNoHistory = 'مفيش تعديلات لسه.';
  static const ceNeedName = 'اكتب اسم الزبون.';
  static const ceBadPrice = 'السعر لازم يكون رقم.';
  static const ceBadTime = 'اكتب الساعة زي 3:40.';
  static const ceNeedDate = 'اختار التاريخ.';
  static const ceNeedReason = 'اكتب سبب التعديل.';
  static const ceNeedCancelReason = 'اكتب سبب الإلغاء الأول.';
  static const ceBadValue = 'فيه قيمة مش مظبوطة.';
  static const ceNotFound = 'القصة دي مش موجودة.';
  static const ceFailed = 'التعديل ماتسجلش. جرب تاني.';
  static String ceShareOf(String name) => 'نصيب $name';
  static String cePaidDiff(String pounds) => 'الزبون دفع الفرق $pounds جنيه';
  static String ceBackDiff(String pounds) => 'رجّعنا للزبون $pounds جنيه';
  static const ceSaved = 'التعديل اتحفظ';
  static const ceSavedNoReceipt = 'التعديل اتحفظ، بس الإيصال ماظهرش.';
  static const ceCancelTitle = 'تلغي القصة؟';
  static String ceCancelText(String price, String share, String barber) =>
      'هيرجع للزبون $price جنيه، وينزل $share من نصيب $barber. '
      'القصة هتفضل ظاهرة كملغية.';
  static const ceCancelYes = 'أيوه، الغيها';
  static const ceCancelledToast = 'القصة اتلغت';
  static const ceHistoryCancelled = 'اتلغت';
  static const ceBecame = 'بقى';
  static const ceWhy = 'السبب';
  static const actionEditCut = 'تعدل قصة';
  static const actionCancelCut = 'تلغي قصة';
  static const actionRefund = 'ترجّع منتج';

  // The receipt of a cut and its product refunds
  static const crProducts = 'المنتجات';
  static const crRefund = 'رجّع';
  static const crRefunded = 'اترجّع';
  static const crNoProducts = 'مفيش منتجات في الإيصال ده.';
  static String crReasonTitle(String name) => 'ترجّع $name؟';
  static const crReasonLabel = 'سبب الاسترجاع';
  static const crNeedReason = 'اكتب سبب الاسترجاع.';
  static const crDone = 'المنتج رجع للمخزن';
  static const crAlready = 'المنتج ده اترجّع قبل كده.';
  static const crFailed = 'الاسترجاع ماتسجلش. جرب تاني.';

  // Team screen (words as in the mockup)
  static const stBarbers = 'الحلاقين';
  static const stWorkers = 'العاملين';
  static const stNewBarber = 'حلاق جديد';
  static const stNewWorker = 'عامل جديد';
  static const stOffToday = 'إجازة النهارده';
  static const stBackToWork = 'ارجع الشغل';
  static const stIsOff = 'إجازة النهارده';
  static const stWorking = 'شغال النهارده';
  static const stWorkingWorker = 'في الشغل النهارده';
  static String stOffWarn(int n) => 'خد بالك: عنده $n حجز لسه ماتنقلش';
  static const stOffMarked = 'اتسجلت إجازة';
  static const dayLetters = ['ح', 'ن', 'ث', 'ر', 'خ', 'ج', 'س'];
  static const stDayOff = 'إجازة';
  static const stRecordBtn = 'شوف قصاته ونصيبه';
  static const stPayBtn = 'حسابه';
  static const stEditBtn = 'تعديل';
  static const stUnlock = 'افتح الأرقام';
  static const stHours = 'الشغل';
  static String stCountMonth(int n) => 'قصات الشهر: $n';
  static String stShareMonth(String pounds) => 'نصيبه: $pounds جنيه';
  static String stSalary(String pounds) => 'المرتب: $pounds جنيه';
  static const stLoadFailed = 'مقدرتش أفتح الفريق. جرب تاني.';
  static const stNoStaff = 'مفيش حد هنا لسه.';
  static const actionStaffNumbers = 'تشوف الأرقام';
  static const actionStaffRecord = 'تشوف السجل';
  static const actionStaffPay = 'تغير طريقة الحساب';
  static const actionStaffAdd = 'تضيف للفريق';
  static const actionStaffEdit = 'تعدل بيانات الفريق';

  // Add or edit a person
  static const sfNewBarber = 'حلاق جديد';
  static const sfNewWorker = 'عامل جديد';
  static String sfEdit(String name) => 'تعديل $name';
  static const sfName = 'الاسم';
  static const sfRole = 'الشغلانة';
  static const sfHours = 'ساعات الشغل';
  static const sfSalary = 'المرتب';
  static const sfPct = 'نسبته %';
  static const sfWeekly = 'يوم الإجازة';
  static const sfRemove = 'شيله من الفريق';
  static const sfBarberRole = 'حلاق';
  static const sfNeedName = 'اكتب الاسم.';
  static const sfBadSalary = 'المرتب لازم رقم.';
  static const sfBadPct = 'النسبة من 0 إلى 100.';
  static const sfHasBookings = 'عنده حجوزات جاية. انقلها الأول.';
  static const sfLastBarber = 'لازم يفضل حلاق واحد على الأقل.';
  static const sfRemoved = 'اتشال من الفريق';
  static const sfSaved = 'اتحفظ';
  static const sfFailed = 'ماتسجلش. جرب تاني.';

  // A person's record
  static String rcTitle(String name) => 'سجل $name';
  static const recToday = 'اليوم';
  static const recWeek = 'الأسبوع';
  static const recMonth = 'الشهر';
  static const recAll = 'كله';
  static const recShareSince = 'نصيبه من أول الشهر';
  static const recCuts = 'عدد القصات';
  static const recIncome = 'دخّل للصالون';
  static const recPayKind = 'بيتحاسب';
  static const recBase = 'المرتب';
  static const recAdvances = 'سلف';
  static const recPaid = 'اتصرفله';
  static const recDue = 'فاضل ليه';
  static const recPrint = 'اطبع كشف حسابه';
  static const recNoCuts = 'مفيش قصات في المدة دي.';
  static const recPrintFailed = 'الكشف ماتطبعش.';
  static const recSheetTitle = 'كشف حساب';
  static const recShares = 'نصيبه';
  static const recAllCuts = 'كل القصات';
  static const recLast7 = 'آخر 7 أيام';
  static String recPercent(int p) => 'نسبة $p%';
  static const recSalaryKind = 'مرتب ثابت';
  static String recCutsN(int n) => n == 1 ? 'قصة واحدة' : '$n قصات';

  // How a barber is paid
  static String psTitle(String name) => '$name بيتحاسب إزاي';
  static const psPercent = 'نسبة';
  static const psPercentHint = 'بياخد نسبة من كل قصة.';
  static const psPercentUnit = '% من كل قصة';
  static const psSalary = 'مرتب ثابت';
  static const psSalaryHint = 'مرتب كل شهر، من غير نسبة.';
  static const psSalaryUnit = 'جنيه في الشهر';
  static const psNote =
      'التغيير يمشي على القصات الجديدة. القصات القديمة تفضل زي ما هي.';
  static const psBadPct = 'النسبة من 0 إلى 100';
  static const psBadSalary = 'المرتب لازم رقم من صفر وفوق.';
  static const psSaved = 'اتحفظ. يمشي على القصات الجديدة.';
  static const psLoadFailed = 'مقدرتش أقرا طريقة الدفع. ارجع وجرب تاني.';
}
