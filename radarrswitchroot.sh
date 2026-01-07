#!/bin/bash

# Radarr Movie Manager Script - Interactive TUI
# Usage: ./radarrswitchroot.sh

# Configuration file path
CONFIG_FILE=".radarrswitchroot.conf"

# Check if fzf is installed
if ! command -v fzf &> /dev/null; then
    echo "Error: fzf is not installed. Please install it first:"
    echo "  macOS: brew install fzf"
    echo "  Linux: sudo apt install fzf"
    exit 1
fi

# Check if jq is installed
if ! command -v jq &> /dev/null; then
    echo "Error: jq is not installed. Please install it first:"
    echo "  macOS: brew install jq"
    echo "  Linux: sudo apt install jq"
    exit 1
fi

# Function to setup configuration
setup_config() {
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🔧 First Time Setup"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
    
    # Prompt for Radarr URL
    read -p "Enter Radarr URL (e.g., https://radarr.example.com): " RADARR_URL
    RADARR_URL=$(echo "$RADARR_URL" | xargs)  # Trim whitespace
    
    # Prompt for API Key
    read -p "Enter Radarr API Key: " API_KEY
    API_KEY=$(echo "$API_KEY" | xargs)  # Trim whitespace
    
    echo ""
    echo "📡 Fetching root folders from Radarr..."
    
    # Fetch root folders from Radarr
    ROOT_FOLDERS=$(curl -s -X GET "$RADARR_URL/api/v3/rootfolder" \
        -H "X-Api-Key: $API_KEY")
    
    if [ -z "$ROOT_FOLDERS" ] || [ "$ROOT_FOLDERS" == "[]" ]; then
        echo "❌ Error: Failed to fetch root folders. Please check your URL and API key."
        exit 1
    fi
    
    # Format root folders for fzf
    FOLDER_LIST=$(echo "$ROOT_FOLDERS" | jq -r '.[] | "\(.id)|\(.path)|\(.freeSpace // 0)"' | \
        awk -F'|' '{
            freeSpace = $3 / 1073741824  # Convert to GB
            printf "%3d │ %-60s │ %.1f GB free\n", $1, $2, freeSpace
        }')
    
    if [ -z "$FOLDER_LIST" ]; then
        echo "❌ Error: No root folders found"
        exit 1
    fi
    
    echo ""
    echo "Select target root folder:"
    echo ""
    
    # Use fzf to select root folder
    SELECTED_FOLDER=$(echo "$FOLDER_LIST" | fzf \
        --height=60% \
        --border \
        --header="ID  │ Path                                                         │ Free Space" \
        --header-first \
        --prompt="📁 Select root folder: " \
        --pointer="▶")
    
    if [ -z "$SELECTED_FOLDER" ]; then
        echo "❌ Setup cancelled"
        exit 0
    fi
    
    # Extract folder path from selection
    NEW_ROOT_FOLDER=$(echo "$SELECTED_FOLDER" | awk -F'│' '{print $2}' | xargs)
    
    # Save configuration
    cat > "$CONFIG_FILE" <<EOF
RADARR_URL="$RADARR_URL"
API_KEY="$API_KEY"
NEW_ROOT_FOLDER="$NEW_ROOT_FOLDER"
EOF
    
    chmod 600 "$CONFIG_FILE"  # Secure the config file
    
    echo ""
    echo "✅ Configuration saved to $CONFIG_FILE"
    echo ""
}

# Load or create configuration
if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
    echo "📝 Loaded configuration from $CONFIG_FILE"
    echo "   Radarr: $RADARR_URL"
    echo "   Target: $NEW_ROOT_FOLDER"
    echo ""
    read -p "Press Enter to continue or 'r' to reconfigure: " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Rr]$ ]]; then
        setup_config
        source "$CONFIG_FILE"
    fi
else
    setup_config
fi

echo "📡 Fetching movie list from Radarr..."

# Fetch all movies from Radarr
ALL_MOVIES=$(curl -s -X GET "$RADARR_URL/api/v3/movie" \
    -H "X-Api-Key: $API_KEY")

if [ -z "$ALL_MOVIES" ] || [ "$ALL_MOVIES" == "[]" ]; then
    echo "Error: Failed to fetch movies or no movies found in Radarr"
    exit 1
fi

# Filter movies not already in target root folder and create list
# Note: sizeOnDisk is in bytes, convert to GB with 2 decimal places
MOVIE_LIST=$(echo "$ALL_MOVIES" | jq -r --arg target "$NEW_ROOT_FOLDER" \
    '.[] | select(.path | startswith($target) | not) | 
    [.id, "\(.title) (\(.year // "Unknown"))", (((.sizeOnDisk // 0) / 1073741824 * 100 | floor) / 100)] | 
    @tsv' | \
    sort -t$'\t' -k3,3rn | \
    while IFS=$'\t' read -r id title size; do
        # Truncate title if too long, pad to exactly 65 chars
        title_display=$(printf "%-65.65s" "$title")
        printf "%s:::%-65s %8.2f GB\n" "$id" "$title" "$size"
    done)

if [ -z "$MOVIE_LIST" ]; then
    echo "All movies are already in the target root folder: $NEW_ROOT_FOLDER"
    echo "No movies to process."
    exit 0
fi

MOVIE_COUNT=$(echo "$MOVIE_LIST" | wc -l | xargs)
echo "Found $MOVIE_COUNT movie(s) not in target folder"
echo ""
echo "Select movies to process (Tab to select multiple, Enter to confirm, Esc to cancel):"
echo ""

# Use fzf for interactive selection
SELECTED=$(echo "$MOVIE_LIST" | fzf \
    --multi \
    --delimiter=':::' \
    --with-nth=2 \
    --height=80% \
    --border \
    --prompt="🎬 " \
    --pointer="▶")

# Check if user cancelled selection
if [ -z "$SELECTED" ]; then
    echo "Operation cancelled"
    exit 0
fi

# Count selected movies
SELECTED_COUNT=$(echo "$SELECTED" | wc -l | xargs)

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Selected $SELECTED_COUNT movie(s)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Confirm action
read -p "⚠️  This will delete movie files and move to '$NEW_ROOT_FOLDER'. Continue? (y/N): " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Operation cancelled"
    exit 0
fi

echo ""

# Process each selected movie
CURRENT=0
echo "$SELECTED" | while IFS= read -r line; do
    CURRENT=$((CURRENT + 1))
    
    # Extract movie ID and title from selection
    MOVIE_ID=$(echo "$line" | cut -d':' -f1)
    MOVIE_TITLE=$(echo "$line" | cut -d':' -f4-)
    
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "Processing [$CURRENT/$SELECTED_COUNT]: $MOVIE_TITLE (ID: $MOVIE_ID)"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Step 1: Get movie details
    echo "📥 Fetching movie details..."
    MOVIE_DATA=$(curl -s -X GET "$RADARR_URL/api/v3/movie/$MOVIE_ID" \
        -H "X-Api-Key: $API_KEY")

    if [ -z "$MOVIE_DATA" ]; then
        echo "❌ Error: Failed to fetch movie details"
        continue
    fi

    echo "✓ Movie details retrieved"

    # Step 2: Get and delete all movie files
    echo "🗑️  Fetching movie files..."
    MOVIE_FILES=$(curl -s -X GET "$RADARR_URL/api/v3/moviefile?movieId=$MOVIE_ID" \
        -H "X-Api-Key: $API_KEY")

    FILE_IDS=$(echo "$MOVIE_FILES" | jq -r '.[].id')

    if [ -z "$FILE_IDS" ]; then
        echo "⚠️  No movie files found to delete"
    else
        FILE_COUNT=$(echo "$FILE_IDS" | wc -l | xargs)
        echo "🗑️  Deleting $FILE_COUNT movie file(s)..."
        
        for FILE_ID in $FILE_IDS; do
            curl -s -X DELETE "$RADARR_URL/api/v3/moviefile/$FILE_ID" \
                -H "X-Api-Key: $API_KEY" > /dev/null
            echo "  ✓ Deleted file ID: $FILE_ID"
        done
        
        echo "✓ All movie files deleted"
    fi

    # Step 3: Update movie with new root folder
    echo "📁 Updating root folder to: $NEW_ROOT_FOLDER"

    # Get movie title for the new path
    MOVIE_TITLE_FOR_PATH=$(echo "$MOVIE_DATA" | jq -r '.title')
    MOVIE_YEAR=$(echo "$MOVIE_DATA" | jq -r '.year')
    NEW_PATH="$NEW_ROOT_FOLDER/$MOVIE_TITLE_FOR_PATH ($MOVIE_YEAR)"

    echo "  New path: $NEW_PATH"

    # Parse and update movie data with new root folder and path
    UPDATED_MOVIE=$(echo "$MOVIE_DATA" | jq --arg path "$NEW_PATH" --arg root "$NEW_ROOT_FOLDER" '.path = $path | .rootFolderPath = $root')

    UPDATE_RESPONSE=$(curl -s -X PUT "$RADARR_URL/api/v3/movie/$MOVIE_ID" \
        -H "X-Api-Key: $API_KEY" \
        -H "Content-Type: application/json" \
        -d "$UPDATED_MOVIE")

    if [ $? -eq 0 ]; then
        echo "✓ Root folder updated"
    else
        echo "❌ Error: Failed to update root folder"
        continue
    fi

    # Step 4: Trigger movie search
    echo "🔍 Starting movie search..."
    SEARCH_RESPONSE=$(curl -s -X POST "$RADARR_URL/api/v3/command" \
        -H "X-Api-Key: $API_KEY" \
        -H "Content-Type: application/json" \
        -d "{\"name\":\"MoviesSearch\",\"movieIds\":[$MOVIE_ID]}")

    echo "✓ Search initiated"
    echo "✅ Done processing '$MOVIE_TITLE'"
done

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "✅ All movies processed successfully!"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

