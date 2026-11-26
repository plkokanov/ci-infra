#!/bin/sh

set -o errexit
set -o nounset

filepath="$1"
if [ -z "$filepath" ]; then
  echo "Please specify a path to the images.yaml configuration file as the first argument."
  exit 1
fi

# Track if any errors occurred
errors=0

# Loop over the images in the YAML
for image in $(yq '.images[] | @json' "$filepath"); do
  source=$(echo $image | yq '.source')
  destination=$(echo $image | yq '.destination')
  # Loop over the tags for the current image
  for tag in $(echo $image | yq '.tags[]'); do
    # Only copy a tag that does not yet exist at the destination; if it already exists, verify
    # the source digest still matches and fail loudly on drift instead of overwriting.
    #
    # Resolve the destination digest. A missing destination tag is the expected "not yet
    # mirrored" case, so temporarily disable errexit and ignore crane's error output.
    set +o errexit
    dest_digest=$(crane digest "$destination:$tag" 2>/dev/null)
    set -o errexit

    if [ -z "$dest_digest" ]; then
      # Destination tag absent: perform the first mirror of this tag.
      set +o errexit
      crane copy "$source:$tag" "$destination:$tag"
      if [ $? -ne 0 ]; then
        echo "Error copying $source:$tag to $destination:$tag"
        errors=$((errors + 1))
      fi
      set -o errexit
    else
      # Destination tag already mirrored: compare the source digest to detect upstream drift.
      set +o errexit
      src_digest=$(crane digest "$source:$tag" 2>/dev/null)
      set -o errexit

      if [ -z "$src_digest" ]; then
        echo "WARNING: cannot resolve source digest for $source:$tag (upstream tag missing or unreachable)"
        errors=$((errors + 1))
      elif [ "$src_digest" = "$dest_digest" ]; then
        echo "Skipping $destination:$tag (already mirrored, digest matches $dest_digest)"
      else
        echo "DRIFT DETECTED for $source:$tag: source=$src_digest dest=$dest_digest - refusing to overwrite mirrored tag"
        errors=$((errors + 1))
      fi
    fi
  done
done

# Exit with error if any copy or drift check failed
if [ $errors -gt 0 ]; then
  echo "Failed to mirror $errors image(s)"
  exit 1
fi

echo "All images mirrored successfully"
