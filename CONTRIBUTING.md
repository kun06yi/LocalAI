# Contributing

Use Xcode 26 or later with an iOS 26+ SDK and run Scripts/bootstrap.sh after cloning. Keep the engine isolated in its actor. Prefer small pull requests with a reproduction or relevant test. Update English and Simplified Chinese interface strings together.

Run Scripts/test.sh with TEST_GGUF set to an absolute path to a trusted model, then run Scripts/ipa.sh. For changes to inference or lifecycle behavior, report the device, model hash, context, thermal state and test conditions. Distinguish Mac results from device measurements. Exclude model weights, signing assets and user data from diffs.

