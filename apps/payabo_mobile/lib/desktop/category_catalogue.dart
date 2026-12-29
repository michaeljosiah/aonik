part of 'workspace.dart';

// Offline snapshot of Aonik.PersonalFinance TransactionCategoryReference.
const stockCategories = <String, List<String>>{
  'Income': [
    'Salary',
    'Freelance',
    'Benefits',
    'Refund',
    'Interest',
    'Rental Income',
    'Side Hustle'
  ],
  'Transfer In': ['Own Account', 'Received Transfer'],
  'Transfer Out': ['Own Account', 'Sent Transfer'],
  'Family Support': [
    'Remittance',
    'Family Allowance',
    'School Fees',
    'Medical Support'
  ],
  'Housing': [
    'Rent',
    'Mortgage',
    'Repairs & Maintenance',
    'Furnishing',
    'Property Tax'
  ],
  'Groceries': ['Supermarket', 'Market', 'Online Grocery', 'Alcohol & Drinks'],
  'Eating Out': [
    'Restaurant',
    'Fast Food',
    'Café & Coffee',
    'Food Delivery',
    'Takeaway'
  ],
  'Transport': [
    'Fuel',
    'Public Transit',
    'Ride Hailing',
    'Parking',
    'Car Maintenance',
    'Tolls'
  ],
  'Bills': [
    'Electricity',
    'Water',
    'Gas',
    'Phone & Mobile',
    'Internet',
    'Insurance',
    'Council Tax / Rates',
    'Waste & Sewage',
    'TV Licence'
  ],
  'Health': [
    'Doctor / GP',
    'Pharmacy',
    'Hospital',
    'Dental',
    'Optical',
    'Mental Health'
  ],
  'Education': [
    'Tuition Fees',
    'Courses & Training',
    'Books & Materials',
    'Exams & Certification'
  ],
  'Shopping': [
    'Clothing & Accessories',
    'Electronics',
    'Home & Garden',
    'Online Shopping',
    'Department Store'
  ],
  'Personal Care': ['Haircut & Barber', 'Beauty & Spa', 'Cosmetics'],
  'Gifts': ['Gift Card', 'Present', 'Flowers'],
  'Entertainment': [
    'Cinema',
    'Gaming',
    'Events & Concerts',
    'Gambling & Betting'
  ],
  'Subscriptions': [
    'Streaming',
    'Music',
    'Software',
    'News & Magazines',
    'Cloud Storage'
  ],
  'Travel': [
    'Flights',
    'Hotel & Accommodation',
    'Car Rental',
    'Travel Booking'
  ],
  'Fitness': ['Gym Membership', 'Sports & Activities', 'Equipment'],
  'Pets': ['Pet Food', 'Vet', 'Pet Supplies'],
  'Savings': ['Emergency Fund', 'Goal Savings', 'Fixed Deposit'],
  'Investments': ['Stocks & Shares', 'Crypto', 'Funds & ISA', 'Pension'],
  'Loan Payments': [
    'Personal Loan',
    'Buy Now Pay Later',
    'Credit Card',
    'Student Loan'
  ],
  'Bank Fees': [
    'Overdraft Fee',
    'ATM Fee',
    'Card Fee',
    'Foreign Transaction Fee',
    'SMS Alert Fee'
  ],
  'Charity': ['Donation', 'Religious Giving', 'Crowdfunding'],
  'Other': [],
  'Uncategorized': [],
};

const categorySeparator = ' › ';
// Desktop bill detail extends the shared reference catalogue.
const mobileCategories = [
  'Bills › Mobile airtime',
  'Bills › Mobile extras',
  'Bills › Mobile calls',
  'Bills › Mobile roaming',
];
String categoryRoot(String label) => label.split(categorySeparator).first;
bool matchesBudget(String transaction, String budget) {
  final key = normalise(budget);
  return normalise(transaction) == key ||
      (key == 'bills › phone & mobile' &&
          mobileCategories.contains(transaction)) ||
      normalise(categoryRoot(transaction)) == key;
}

extension CategoryCatalogue on Workspace {
  Iterable<String> get categoryNames sync* {
    for (final p in stockCategories.entries) {
      yield p.key;
      for (final child in p.value) {
        yield '${p.key}$categorySeparator$child';
      }
    }
    for (final name in mobileCategories) {
      if (!customCategories.contains(name)) yield name;
    }
    yield* customCategories;
  }

  String? categoryNamed(String label) =>
      categoryNames.where((v) => normalise(v) == normalise(label)).firstOrNull;

  String createCategory(String name, {String? parent}) {
    final leaf = name.trim();
    final root = parent == null ? null : categoryNamed(parent);
    if ((parent != null &&
            (root == null ||
                root.contains(categorySeparator) ||
                isPlaceholderCategory(root))) ||
        leaf.isEmpty ||
        leaf.length > 72 ||
        isPlaceholderCategory(leaf) ||
        RegExp(r'[›\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
            .hasMatch(name)) {
      throw const FormatException(
          'Use a specific category and an existing top-level parent.');
    }
    final label = root == null ? leaf : '$root$categorySeparator$leaf';
    if (label.length > 160 || categoryNamed(label) != null) {
      throw const FormatException('Category already exists.');
    }
    customCategories.add(label);
    return label;
  }

  void putBudget(String label, int pence) {
    if (isPlaceholderCategory(label) ||
        pence <= 0 ||
        pence > 999999999999 ||
        RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
            .hasMatch(label)) {
      throw const FormatException(
          'Specify a spending category and positive monthly limit.');
    }
    for (final key in budgets.keys) {
      if (normalise(key) != normalise(label) &&
          (matchesBudget(key, label) || matchesBudget(label, key))) {
        throw const FormatException(
            'Use either a parent budget or separate subcategory budgets to avoid double counting.');
      }
    }
    final key =
        budgets.keys.where((k) => normalise(k) == normalise(label)).firstOrNull;
    budgets[key ?? label.trim()] = pence;
  }
}
