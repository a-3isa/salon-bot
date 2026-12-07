/// Every Arabic text of the app lives here. Later tasks add to it.
abstract final class S {
  // App
  static const appName = 'مقص';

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
  static const actionServiceSave = 'تحفظ خدمة';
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
  static const payNoPrice = 'فيه خدمة ملهاش سعر. حط سعرها من الإعدادات الأول.';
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
  static const rvLoadFailed = 'مقدرتش أفتح الإيصال. البيع اتسجل، متدفعش تاني.';
  static const payPrintFailed = 'الإيصال ماتطبعش. القصة اتحفظت.';
  static const payClockWentBack =
      'ساعة الجهاز رجعت لورا. اظبط الساعة عشان الوقت يطلع صح.';

  // Cuts screen (words as in the mockup)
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
  static const ctTotalIncomeNet = 'الدخل بعد الخصم';
  static const ctTotalSalonNet = 'للصالون بعد الخصم';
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
  static const sfPayKind = 'بيتحاسب إزاي';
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

  // Money screen (words as in the mockup)
  static const done = 'تم';
  static const actionOpenMoney = 'تفتح الحسابات';
  static const actionExpense = 'تصرف مصروف';
  static const actionExpenseEdit = 'تعدل مصروف';
  static const actionAdvance = 'تدي سلفة';
  static const actionPaySalary = 'تصرف مرتب';
  static const actionStock = 'تغير المخزن';
  static const actionCloseDay = 'تقفل اليوم';
  static const actionChangePassword = 'تغير كلمة السر';
  static const mnToday = 'اليوم';
  static const mnExpenses = 'المصاريف';
  static const mnSalaries = 'المرتبات';
  static const mnStock = 'المخزن';
  static const mnLoadFailed = 'مقدرتش أفتح الحسابات. جرب تاني.';

  // Money: today
  static const tdIncome = 'دخل النهارده';
  static const tdExpenses = 'مصاريف';
  static const tdCuts = 'القصات';
  static const tdShare = 'نصيبه';
  static const tdDrawer = 'درج الكاش';
  static const tdOpening = 'أول اليوم';
  static const tdCash = 'دخل كاش';
  static const tdAdvances = 'سلف';
  static const tdSalaries = 'مرتبات';
  static const tdExpected = 'لازم يكون فيه';
  static String tdLastClose(String pounds) => 'آخر قفل: اتعد $pounds';
  static const tdBalanced = 'مظبوط';
  static String tdMore(String pounds) => 'زيادة $pounds جنيه';
  static String tdLess(String pounds) => 'ناقص $pounds جنيه';
  static const tdClose = 'اقفل اليوم';
  static const tdCloseAgain = 'عدّ الدرج تاني';

  // Money: close the day
  static const cdTitle = 'اقفل اليوم';
  static String cdInfo(String pounds) => 'لازم يكون فيه $pounds جنيه.';
  static const cdExpected = 'اللي المفروض يكون في الدرج';
  static const cdCounted = 'عدّ الكاش واكتب المبلغ';
  static const cdConfirm = 'اقفل';
  static const cdNeedAmount = 'اكتب المبلغ اللي في الدرج.';
  static const cdBalanced = 'اليوم اتقفل، الدرج مظبوط';
  static String cdMore(String pounds) => 'اليوم اتقفل، زيادة $pounds جنيه';
  static String cdLess(String pounds) => 'اليوم اتقفل، ناقص $pounds جنيه';
  static const cdFailed = 'القفل ماتسجلش. جرب تاني.';

  // Money: expenses
  static const exMonthTotal = 'مصاريف الشهر';
  static const exDate = 'التاريخ';
  static const exName = 'المصروف';
  static const exAmount = 'المبلغ';
  static const exNote = 'ملاحظة';
  static const exEmpty = 'لسه مفيش مصاريف.';
  static const exNew = 'مصروف جديد';
  static const exEdit = 'تعديل مصروف';
  static const exInfo = 'المصاريف بتطلع من درج الكاش.';
  static const exNeedName = 'اكتب المصروف على إيه.';
  static const exNeedAmount = 'اكتب المبلغ.';
  static const exPay = 'اصرف واطبع';
  static const exAddClosed = 'اليوم ده اتقفل. مينفعش تضيف مصروف جديد فيه.';
  static const exClosed = 'اليوم ده اتقفل. المصروف مش هيتعدل.';
  static const exFailed = 'المصروف ماتسجلش. جرب تاني.';
  static const exPrintFailed = 'المصروف اتسجل، بس الإيصال ماتطبعش.';

  // Money: slips (printed on the small paper)
  static const slipExpense = 'إيصال مصروف';
  static const slipSalary = 'إيصال صرف مرتب';
  static const slipName = 'الاسم';
  static const slipMonth = 'شهر';
  static const slipPaidBefore = 'اتصرف قبل كده';
  static const slipAmount = 'المصروف';
  static const slipSign = 'التوقيع: ................';

  // Money: salaries
  static String slUnpaid(String month) => 'لسه ماتصرفش من مرتبات $month';
  static const slPrevMonth = 'الشهر اللي فات';
  static const slNextMonth = 'الشهر الجاي';
  static const slName = 'الاسم';
  static const slBase = 'الأساسي';
  static const slShare = 'النسبة';
  static const slAdvances = 'السلف';
  static const slPaid = 'اتصرف';
  static const slDue = 'الباقي';
  static const slCarry = 'من الشهور اللي فاتت';
  static const slPay = 'اصرف واطبع';
  static const slNoDue = 'مفيش باقي';
  static String slAsk(String pounds, String name) =>
      'تصرف $pounds جنيه لـ $name؟';
  static const slAskText = 'المبلغ هيطلع من درج الكاش، وهيتطبع إيصال صرف.';
  static String slNothing(String name) =>
      'مفيش مرتب باقي يتصرف لـ $name في الشهر ده.';
  static const slRefused =
      'مش هينفع تصرف مرتب الشهر ده. يا لسه ماجاش، يا فيه شهر بعده اتصرف خلاص.';
  static const slFailed = 'الصرف ماتسجلش. جرب تاني.';
  static const slChanged = 'المبلغ اتغير. اضغط صرف تاني وشوف المبلغ الجديد.';
  static String slDone(String name) => 'اتصرف مرتب $name';
  static const slPrintFailed = 'المرتب اتصرف، بس الإيصال ماتطبعش.';
  static const slNoStaff = 'مفيش حد في الفريق لسه.';

  // Money: advances
  static const adNew = 'سلفة جديدة';
  static const adWho = 'لمين';
  static const adAmount = 'المبلغ';
  static const adNeedAmount = 'اكتب المبلغ.';
  static const adSaved = 'السلفة اتسجلت وطلعت من الدرج';
  static const adFailed = 'السلفة ماتسجلتش. جرب تاني.';

  // Money: stock
  static const skProduct = 'المنتج';
  static const skQty = 'موجود';
  static const skMin = 'أقل عدد';
  static const skBuy = 'بنشتريه';
  static const skSell = 'بنبيعه';
  static const skValue = 'قيمته';
  static const skEdit = 'زوّد أو عدّل';
  static const skLow = 'محتاج تشتري';
  static const skNew = 'منتج جديد';
  static const skName = 'الاسم';
  static const skCount = 'العدد';
  static const skAdded = 'وصل كام جديد';
  static const skBuyPrice = 'بنشتريه بكام';
  static const skSellPrice = 'بنبيعه بكام';
  static const skInfo = 'العدد الجديد بيتسجل كمصروف من الدرج.';
  static const skNeedName = 'اكتب اسم المنتج.';
  static const skBadNumbers = 'اكتب أرقام بس.';
  static const skEmpty = 'مفيش منتجات لسه.';
  static const skSaved = 'المنتج اتحفظ';
  static const skFailed = 'المنتج ماتحفظش. جرب تاني.';

  // Settings (words as in the mockup)
  static const seSalon = 'الصالون';
  static const seName = 'الاسم';
  static const sePhone = 'التليفون';
  static const seCapacity = 'كام زبون في الموعد';
  static const seLogo = 'اللوجو';
  static const sePickLogo = 'اختار لوجو';
  static const seRemoveLogo = 'شيل اللوجو';
  static const seLogoBig = 'اللوجو كبير. اختار صورة أصغر من 300 كيلوبايت.';
  static const seLogoFailed = 'مقدرتش أفتح الصورة دي.';
  static const seColors = 'الألوان';
  static const seThemeNames = ['Signboard', 'Mint', 'Rose', 'Night'];
  static const seHours = 'ساعات الشغل والمواعيد';
  static const seOpen = 'يفتح الساعة';
  static const seClose = 'يقفل الساعة';
  static const seLength = 'طول الموعد بالدقيقة';
  static const seHoursHint =
      'اكتب الساعة من 0 لـ 23 زي 13:00. القفل بعد نص الليل اكتبه زي 1:00.';
  static String seWindowsCount(int n) => 'عدد المواعيد: $n';
  static const seDays = 'كام يوم قدام ينفع يتحجز';
  static const seCash = 'الكاش أول اليوم (بالجنيه)';
  static const seReceiptNumber = 'رقم الإيصال على الورقة';
  static const seReceiptNumberOn = 'يتطبع';
  static const seReceiptNumberOff = 'ميتطبعش';
  static const sePickPrinter = 'اختار طابعة';
  static const seSaved = 'اتحفظ';
  static const seFailed = 'مقدرتش أحفظ الإعدادات. جرب تاني.';
  static const seNeedName = 'اكتب اسم الصالون.';
  static const aboutTitle = 'عن مقص';
  static String aboutVersion(String name, String version) =>
      '$name - الإصدار $version';
  static const aboutContact = 'للتواصل والدعم:';
  static const seBadHours = 'اكتب الساعة زي 13:00.';
  static String seHoursTooLate(String start) =>
      'وقت القفل بعد بداية يوم الشغل الجديد (الساعة $start). خليه قبلها.';
  static const seBadLength = 'طول الموعد لازم يكون رقم أكبر من صفر.';
  static const seNoWindow =
      'الساعات دي مش بتعمل ولا موعد. زوّد ساعات الشغل أو قلّل طول الموعد.';
  static const seBadCapacity = 'عدد الزبائن في الموعد لازم يكون 1 أو أكتر.';
  static const seBadDays = 'عدد الأيام لازم يكون من 1 لـ 60.';
  static const seBadCash = 'الكاش لازم يكون رقم.';
  static String seHoursLocked(int n) =>
      'مش هينفع تغيّر ساعات الشغل أو طول الموعد وفيه $n حجز من النهارده '
      'ورايح. الحجوزات هتتحرك من مكانها. الغي الحجوزات الأول.';

  // Settings: services
  static const svTitle = 'الخدمات والأسعار';
  static const svNew = 'خدمة جديدة';
  static const svEditTitle = 'تعديل خدمة';
  static const svShowApp = 'يظهر في الحجز';
  static const svShowBot = 'يظهر في البوت';
  static const svNoPrice = 'من غير سعر';
  static const svName = 'اسم الخدمة';
  static const svPrice = 'السعر بالجنيه';
  static String svPriceTitle(String name) => 'سعر $name';
  static const svNeedName = 'اكتب اسم الخدمة.';
  static const svBadPrice = 'اكتب السعر بالأرقام.';
  static const svFailed = 'الخدمة ماتحفظتش. جرب تاني.';

  // Settings: password
  static const pwTitle = 'كلمة سر المدير';
  static const pwOld = 'كلمة السر الحالية';
  static const pwNew = 'كلمة السر الجديدة';
  static const pwConfirm = 'اكتب الجديدة تاني';
  static const pwChange = 'غيّر كلمة السر';
  static const pwNeedOld = 'اكتب كلمة السر الحالية.';
  static const pwShort = 'كلمة السر الجديدة لازم تكون 4 حروف على الأقل.';
  static const pwMismatch = 'الكلمتين مش زي بعض.';
  static const pwChanged = 'كلمة السر اتغيرت';
  static const pwFailed = 'كلمة السر ماتغيرتش. جرب تاني.';
  static const auTitle = 'كلمة السر استخدمت في';
  static const auEmpty = 'لسه ماحدش استخدمها.';
  static const auOk = 'نجحت';
  static const auFail = 'غلط';

  // License screen
  static const liTitle = 'تفعيل البرنامج';
  static const liHint = 'ابعت رقم الجهاز ده للدعم وهيبعتلك ملف الترخيص.';
  static const liMachine = 'رقم الجهاز';
  static const liContact = 'لطلب الترخيص كلّم:';
  static const copy = 'انسخ';
  static const copied = 'اتنسخ';
  static const liPick = 'اختار ملف الترخيص';
  static const liPaste = 'أو الصق الترخيص هنا';
  static const liUse = 'فعّل';
  static const liMissing = 'مفيش ترخيص على الجهاز ده.';
  static const liWrongPc = 'الترخيص ده لجهاز تاني.';
  static const liBroken = 'الترخيص ده بايظ أو اتغير.';
  static const liReadFailed = 'مقدرتش أفتح الملف ده.';
  static const liNeedText = 'اختار الملف أو الصق الترخيص الأول.';
  static const liWrongSalon = 'الترخيص ده لصالون تاني';
  static const liWrongSalonHint = 'ركّب الترخيص الصح بتاع صالونك.';
  static const liSaveFailed = 'مقدرتش أحفظ الترخيص. جرب تاني.';

  // First-run setup
  static const suTitle = 'تجهيز الصالون';
  static String suStepOf(int n, int total) => 'خطوة $n من $total';
  static const suNameTitle = 'اسم الصالون واللوجو';
  static const suBackupTitle = 'النسخ الاحتياطي';
  static const suStaffHint = 'ضيف الحلاقين والعمال. لازم حلاق واحد على الأقل.';
  static const suNeedBarber = 'ضيف حلاق واحد على الأقل.';
  static const suServicesHint =
      'شغّل الخدمات اللي بتعملوها. هنسألك على سعر كل خدمة.';
  static const suNeedService = 'شغّل خدمة واحدة على الأقل.';
  static const suPrinterHint =
      'اختار الطابعة اللي هتطبع الإيصالات. تقدر تسيبها وتختارها بعدين.';
  static const suPasswordHint =
      'كلمة السر دي هتتطلب في الأماكن المقفولة. افتكرها كويس.';
  static const suPasswordKept =
      'كلمة السر اتحطت. سيب الخانتين فاضيين لو مش عايز تغيرها.';
  static const suBackupHint =
      'اختار فولدر على الجهاز أو فلاشة. النسخة الاحتياطية هتتحفظ فيه.';
  static const suBackupFolder = 'فولدر النسخ الاحتياطي';
  static const suPickFolder = 'اختار فولدر';
  static const suNeedFolder = 'اختار فولدر للنسخ الاحتياطي.';
  static const suBadFolder = 'الفولدر ده مش موجود.';
  static const suFolderInsideApp =
      'الفولدر ده جوه فولدرات البرنامج (AppData أو فولدر البيانات). '
      'ممكن يتمسح مع البرنامج. اختار فولدر تاني أو فلاشة.';

  // Backup and restore
  static const bkTitle = 'النسخ الاحتياطي';
  static const bkHint =
      'البرنامج بيعمل نسخة كل يوم لوحده، وقبل أي تحديث. النسخة مقفولة بكود الاسترجاع.';
  static const bkNone = 'لسه مفيش نسخة احتياطية';
  static String bkLast(String when) => 'آخر نسخة احتياطية: $when';
  static String bkFolderNow(String path) => 'فولدر النسخ: $path';
  static const bkFolderNone = 'لسه مفيش فولدر نسخ';
  static const bkFolderChange = 'غيّر فولدر النسخ';
  static const actionBackupFolder = 'تغير فولدر النسخ الاحتياطي';
  static const bkFolderSaved = 'فولدر النسخ اتغير';
  static const bkWarnFailed =
      'النسخة الاحتياطية الأخيرة ماتمّتش. افتح الإعدادات وشوف السبب.';
  static const bkWarnOld =
      'بقالها أكتر من يومين مفيش نسخة احتياطية ناجحة. افتح الإعدادات وشوف السبب.';
  static const bkNow = 'اعمل نسخة دلوقتي';
  static const bkMade = 'النسخة اتعملت';
  static const bkRestore = 'استرجع من نسخة';
  static const bkNoFolder = 'اختار فولدر النسخ الاحتياطي الأول.';
  static const bkFolderMissing =
      'فولدر النسخ مش موجود. شوف الفلاشة أو اختار فولدر تاني.';
  static const bkFolderFull =
      'مفيش مكان في فولدر النسخ. فضّي مكان أو اختار فولدر تاني.';
  static const bkFolderLocked = 'مقدرتش أكتب في فولدر النسخ. اختار فولدر تاني.';
  static const bkNoKey =
      'مفيش كود استرجاع متسجل على الجهاز ده، فالنسخ الاحتياطية واقفة. '
      'دوس على "اعمل كود استرجاع جديد" تحت.';
  static const bkNewCode = 'اعمل كود استرجاع جديد';
  static const actionNewCode = 'تعمل كود استرجاع جديد';
  static const bkNewCodeTitle = 'كود استرجاع جديد';
  static const bkNewCodeWarn =
      'النسخ الاحتياطية اللي اتعملت قبل كده هتفضل محتاجة الكود القديم بتاعها. '
      'النسخ الجاية بس هتتفتح بالكود الجديد.';
  static const bkNewCodeWarnHave =
      'فيه كود استرجاع متسجل دلوقتي وهيتبدل بالجديد بعد ما تدوس "حفظت الكود". '
      'احتفظ بالكود القديم عشان نسخك القديمة.';
  static const bkNewCodeDone = 'الكود الجديد اتسجل';
  static const bkBusy = 'فيه نسخة شغالة دلوقتي. استنى شوية.';
  static const bkFailed = 'مقدرتش أعمل النسخة. جرب تاني.';
  static const actionRestore = 'تسترجع نسخة احتياطية';
  static const bkRestoreTitle = 'استرجاع نسخة';
  static String bkRestoreFile(String name) => 'الملف: $name';
  static String bkRestoreWarn(String when) =>
      'كل بيانات الجهاز ده هتتبدل ببيانات النسخة اللي اتعملت $when. '
      'أي حاجة اتعملت بعد التاريخ ده هتضيع، ومنها المرتبات والسلف اللي '
      'اتصرفت. كلمة سر الأدمن هترجع لكلمة السر اللي كانت وقت النسخة دي. '
      'هنحفظ نسخة من البيانات الحالية الأول، وأرقام الإيصالات مش هترجع ورا. '
      'بعد الاسترجاع النسخ الجاية بتتفتح بالكود اللي كتبته، ولازم تقفل '
      'البرنامج وتفتحه تاني.';
  static const bkSureText =
      'متأكد؟ بيانات الجهاز هتتبدل ببيانات النسخة. لو مش متأكد دوس رجوع.';
  static const bkSureGo = 'أيوه، استرجع';
  static String bkRestoreWarnUnreadable(String when) =>
      'ملف بيانات الصالون على الجهاز ده مش بيفتح. هنحطه على جنب (مش '
      'هيتمسح) ونبدله ببيانات النسخة اللي اتعملت $when. أي حاجة اتعملت '
      'بعد التاريخ ده مش هتبقى في البرنامج، ومنها المرتبات والسلف اللي '
      'اتصرفت. كلمة سر الأدمن هترجع لكلمة السر اللي كانت وقت النسخة دي. '
      'بعد الاسترجاع اقفل البرنامج وافتحه تاني.';
  static String bkRestoreWarnSetup(String when) =>
      'اللي اتكتب في البرنامج لحد دلوقتي هيتبدل ببيانات النسخة اللي اتعملت '
      '$when. كلمة سر الأدمن هترجع لكلمة السر اللي كانت وقت النسخة دي. '
      'بعد الاسترجاع اقفل البرنامج وافتحه تاني وكمّل شغل من غير إعداد.';
  static const startRestore = 'استرجع من نسخة احتياطية';
  static const startRestoreHint =
      'لو عندك نسخة احتياطية وكود الاسترجاع، تقدر ترجّع بياناتك من هنا.';
  static const suRestore = 'عندي نسخة احتياطية';
  static const suRestoreHint =
      'جهاز جديد وعندك نسخة احتياطية؟ استرجع بياناتك وكمّل شغل من غير '
      'ما تعمل الإعداد من الأول.';
  static const bkCode = 'كود الاسترجاع';
  static const bkNeedCode = 'اكتب كود الاسترجاع.';
  static const bkRestoreGo = 'استرجع';
  static const bkWrongCode = 'الكود غلط. اتأكد منه وجرب تاني.';
  static const bkDamaged = 'الملف ده تالف أو ناقص. جرب نسخة تانية.';
  static const bkNewer = 'النسخة دي اتعملت ببرنامج أحدث. حدّث البرنامج الأول.';
  static const bkWrongSalon = 'النسخة دي بتاعة صالون تاني.';
  static const bkNotFile = 'الملف ده مش موجود.';
  static const bkCantSaveCurrent =
      'مقدرتش أحفظ نسخة من البيانات الحالية، فمغيّرتش حاجة.';
  static const bkRestoreFailed = 'الاسترجاع ماتمّش. بياناتك زي ما هي.';
  static const bkRestartTitle = 'تم الاسترجاع';
  static const bkRestartText =
      'اقفل البرنامج وافتحه تاني عشان تشتغل على البيانات المسترجعة.';
  static const bkRestartFailedTitle = 'الاسترجاع وقف';
  static const bkRestartFailedText =
      'حصلت مشكلة أثناء الاسترجاع. بياناتك القديمة رجعت زي ما كانت. '
      'اقفل البرنامج وافتحه تاني.';
  static const bkExit = 'اقفل البرنامج';
  static const suCodeTitle = 'كود الاسترجاع';
  static const suCodeHint =
      'الكود ده بيفتح النسخ الاحتياطية لو الجهاز اتغير أو ضاع. بيظهر مرة '
      'واحدة بس ومش متسجل في أي مكان. اطبعه أو اكتبه واحتفظ بيه في مكان آمن.';
  static const suCodeSaved = 'حفظت الكود';
  static const suCodePrint = 'اطبع الكود';
  static const suCodePrinted = 'الكود اتطبع';
  static const suCodePrintFailed =
      'الطباعة ماتمّتش. انسخ الكود أو اكتبه بإيدك.';
  static const suCodeShown =
      'الكود اتعرض قبل كده ومش بيظهر تاني. لو ضاع، مش هتقدر تفتح النسخ '
      'الاحتياطية على جهاز تاني.';
  static const suCodeFailed = 'مقدرتش أجهز الكود. جرب تاني.';
  static const bkSlipTitle = 'كود الاسترجاع';
  static const bkSlipNote = 'احتفظ بالورقة دي في مكان آمن';

  // Forgotten password
  static const rsForgot = 'نسيت كلمة السر';
  static const rsTitle = 'كلمة سر جديدة';
  static const rsHint =
      'ابعت رقم الطلب ده للدعم وهيبعتلك كود. الكود بيشتغل مرة واحدة بس. '
      'خلي الشاشة دي مفتوحة لحد ما الكود يوصل.';
  static const rsChallenge = 'رقم الطلب';
  static const rsCode = 'الكود';
  static const rsRefused = 'الكود ده مش مقبول. اتأكد منه وجرب تاني.';
  static const actionResetPassword = 'تغير كلمة السر بالكود';
}
