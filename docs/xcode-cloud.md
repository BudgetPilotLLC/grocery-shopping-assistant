# PantryCents internal builds

Open ios/PantryCents.xcodeproj and use Integrate → Create Workflow. Choose PantryCents under Edge Business Ventures LLC (P653V38RMK), app 6849405882. Connect only BudgetPilotLLC/grocery-shopping-assistant.

- Name the workflow PantryCents Internal. Choose branch changes on codex/pantrycents-production only. Remove main and pull request triggers. The main branch serves the website.
- Use a released Xcode with iOS 26 or later. Run the PantryCents tests on one iPhone simulator and archive the Release scheme for iOS. Require tests to pass before distribution.
- Add PANTRYCENTS_SUPABASE_ANON_KEY as a secret environment variable using the public app client key from the ignored ios/Config/LocalAuth.xcconfig. The post-clone script validates it. Never supply a service role key or administrator credential.
- Select TestFlight (Internal Testing Only) for the archive. Add the TestFlight Internal Testing post-action for PantryCents Internal. Verify that only the business account is in the group. Leave external testing and App Store submission off.
- Check the next cloud build number against TestFlight and start above the highest existing build. Use 4 or higher if 3 is the last local archive. Check the first build report for tests and archive success, then confirm group assignment in TestFlight.
- Keep the included compute allowance. Avoid uploading the same build number manually.

[Apple first workflow instructions](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow)
