# Bugs

## B1: The pipeline builds the image a second time

Fixed in 1.4.6. The npm script `test:image` ran `npm run build` before `tests/image-contract.sh`. The reusable workflow builds the images in its step `build` and runs `npm test` afterwards, so the test step built the images once more. That build resolved the parent images again; when one had been published in between, the cache missed and the whole image was built a second time.

`test:image` no longer runs `npm run build`; the image contract checks the images the build step built.

Regression: `tests/pipeline-contract.sh`, `test_reads_built_image`.
