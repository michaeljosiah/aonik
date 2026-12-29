# Payabo Desktop category catalogue

Desktop adds four mobile bill categories under Bills. Mobile airtime, Mobile extras, Mobile calls and Mobile roaming roll up into both Bills and Phone & Mobile. Choose a single overall budget or individual limits. The device principal belongs to the loan.

The offline catalogue mirrors [AONIK's transaction reference](../../../../src/Aonik.PersonalFinance/Services/PersonalFinance/TransactionCategoryReference.cs). The 26 categories below contain 103 subcategories. Imported labels and custom entries stay separate. A category alone does not establish ownership or determine whether a payment is held for someone else.

| Group | Category | Subcategories |
| --- | --- | --- |
| Income | Income | Salary, Freelance, Benefits, Refund, Interest, Rental Income, Side Hustle |
| Transfers | Transfer In | Own Account, Received Transfer |
| Transfers | Transfer Out | Own Account, Sent Transfer |
| Transfers | Family Support | Remittance, Family Allowance, School Fees, Medical Support |
| Essentials | Housing | Rent, Mortgage, Repairs & Maintenance, Furnishing, Property Tax |
| Essentials | Groceries | Supermarket, Market, Online Grocery, Alcohol & Drinks |
| Essentials | Eating Out | Restaurant, Fast Food, Café & Coffee, Food Delivery, Takeaway |
| Essentials | Transport | Fuel, Public Transit, Ride Hailing, Parking, Car Maintenance, Tolls |
| Essentials | Bills | Electricity, Water, Gas, Phone & Mobile, Internet, Insurance, Council Tax / Rates, Waste & Sewage, TV Licence |
| Essentials | Health | Doctor / GP, Pharmacy, Hospital, Dental, Optical, Mental Health |
| Essentials | Education | Tuition Fees, Courses & Training, Books & Materials, Exams & Certification |
| Shopping | Shopping | Clothing & Accessories, Electronics, Home & Garden, Online Shopping, Department Store |
| Shopping | Personal Care | Haircut & Barber, Beauty & Spa, Cosmetics |
| Shopping | Gifts | Gift Card, Present, Flowers |
| Lifestyle | Entertainment | Cinema, Gaming, Events & Concerts, Gambling & Betting |
| Lifestyle | Subscriptions | Streaming, Music, Software, News & Magazines, Cloud Storage |
| Lifestyle | Travel | Flights, Hotel & Accommodation, Car Rental, Travel Booking |
| Lifestyle | Fitness | Gym Membership, Sports & Activities, Equipment |
| Lifestyle | Pets | Pet Food, Vet, Pet Supplies |
| Financial | Savings | Emergency Fund, Goal Savings, Fixed Deposit |
| Financial | Investments | Stocks & Shares, Crypto, Funds & ISA, Pension |
| Financial | Loan Payments | Personal Loan, Buy Now Pay Later, Credit Card, Student Loan |
| Financial | Bank Fees | Overdraft Fee, ATM Fee, Card Fee, Foreign Transaction Fee, SMS Alert Fee |
| Services | Charity | Donation, Religious Giving, Crowdfunding |
| Other | Other | — |
| Other | Uncategorized | — |

Use **Planning → Categories** to add a parent or a child. Select a label in **Categorise** or enter the full path, for example `Subscriptions › Software`. A parent budget includes its own exact label and its children. For separate limits, use individual children without a parent limit. Existing text labels are preserved. A plain label such as Software is separate from Subscriptions › Software until explicitly recategorised. Held money and transfers are excluded from personal budgets.
