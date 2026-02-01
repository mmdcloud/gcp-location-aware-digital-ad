"""
Mobile Billboard Dynamic Advertising Service
===========================================

This Cloud Run service handles GPS coordinates from mobile billboards,
uses Google Maps Geocoding API to identify neighborhoods, queries BigQuery
for demographic data, and uses Gemini AI to generate contextual advertising.

Author: Auto-generated
"""

import os
import json
import time
import logging
from datetime import datetime
from typing import Dict, List, Optional, Tuple
from uuid import uuid4

from flask import Flask, request, jsonify
from google.cloud import bigquery
from google.cloud import aiplatform
from google.api_core import retry
import vertexai
from vertexai.generative_models import GenerativeModel, GenerationConfig
import requests

# Configure logging
logging.basicConfig(
    level=os.getenv('LOG_LEVEL', 'INFO'),
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

# Initialize Flask app
app = Flask(__name__)

# Configuration from environment variables
PROJECT_ID = os.getenv('PROJECT_ID')
BIGQUERY_DATASET = os.getenv('BIGQUERY_DATASET')
NEIGHBORHOODS_TABLE = os.getenv('NEIGHBORHOODS_TABLE')
AD_PERFORMANCE_TABLE = os.getenv('AD_PERFORMANCE_TABLE')
GEMINI_MODEL = os.getenv('GEMINI_MODEL', 'gemini-1.5-flash-002')
GEMINI_LOCATION = os.getenv('GEMINI_LOCATION', 'us-central1')
MAPS_API_KEY = os.getenv('MAPS_API_KEY')

# Initialize clients
bigquery_client = bigquery.Client(project=PROJECT_ID)
vertexai.init(project=PROJECT_ID, location=GEMINI_LOCATION)

# Initialize Gemini model
generation_config = GenerationConfig(
    temperature=0.9,
    top_p=0.95,
    top_k=40,
    candidate_count=3,  # Generate 3 options
    max_output_tokens=100,
)

gemini_model = GenerativeModel(
    GEMINI_MODEL,
    generation_config=generation_config,
)


class GeocodeError(Exception):
    """Custom exception for geocoding errors"""
    pass


class BigQueryError(Exception):
    """Custom exception for BigQuery errors"""
    pass


class GeminiError(Exception):
    """Custom exception for Gemini API errors"""
    pass


def reverse_geocode(latitude: float, longitude: float) -> Dict:
    """
    Use Google Maps Geocoding API to get location details from coordinates.
    
    Args:
        latitude: GPS latitude
        longitude: GPS longitude
        
    Returns:
        Dict containing neighborhood, city, state, and other location info
        
    Raises:
        GeocodeError: If geocoding fails
    """
    logger.info(f"Reverse geocoding coordinates: {latitude}, {longitude}")
    
    url = "https://maps.googleapis.com/maps/api/geocode/json"
    params = {
        "latlng": f"{latitude},{longitude}",
        "key": MAPS_API_KEY,
        "result_type": "neighborhood|locality|administrative_area_level_1"
    }
    
    try:
        response = requests.get(url, params=params, timeout=5)
        response.raise_for_status()
        data = response.json()
        
        if data['status'] != 'OK':
            raise GeocodeError(f"Geocoding API error: {data.get('status')}")
        
        if not data.get('results'):
            raise GeocodeError("No results found for coordinates")
        
        # Parse the first result
        result = data['results'][0]
        location_info = {
            'formatted_address': result.get('formatted_address'),
            'neighborhood': None,
            'city': None,
            'state': None,
            'country': None,
            'zip_code': None
        }
        
        # Extract address components
        for component in result.get('address_components', []):
            types = component.get('types', [])
            
            if 'neighborhood' in types:
                location_info['neighborhood'] = component.get('long_name')
            elif 'locality' in types:
                location_info['city'] = component.get('long_name')
            elif 'administrative_area_level_1' in types:
                location_info['state'] = component.get('short_name')
            elif 'country' in types:
                location_info['country'] = component.get('short_name')
            elif 'postal_code' in types:
                location_info['zip_code'] = component.get('long_name')
        
        logger.info(f"Geocoding successful: {location_info['neighborhood']}, {location_info['city']}")
        return location_info
        
    except requests.exceptions.RequestException as e:
        logger.error(f"Geocoding API request failed: {str(e)}")
        raise GeocodeError(f"Failed to connect to Geocoding API: {str(e)}")


def get_neighborhood_demographics(
    neighborhood: Optional[str],
    city: Optional[str],
    state: Optional[str],
    latitude: float,
    longitude: float
) -> Dict:
    """
    Query BigQuery for demographic data about a neighborhood.
    Falls back to nearest neighborhood if exact match not found.
    
    Args:
        neighborhood: Neighborhood name
        city: City name
        state: State abbreviation
        latitude: GPS latitude
        longitude: GPS longitude
        
    Returns:
        Dict containing demographic and interest data
        
    Raises:
        BigQueryError: If query fails
    """
    logger.info(f"Querying demographics for: {neighborhood}, {city}, {state}")
    
    # First try exact match
    query = f"""
    SELECT 
        neighborhood_name,
        city,
        state,
        population,
        median_age,
        median_income,
        primary_demographic,
        local_interests,
        key_landmarks,
        business_density
    FROM `{PROJECT_ID}.{BIGQUERY_DATASET}.{NEIGHBORHOODS_TABLE}`
    WHERE 1=1
    """
    
    conditions = []
    if neighborhood:
        conditions.append(f"LOWER(neighborhood_name) = LOWER('{neighborhood}')")
    if city:
        conditions.append(f"LOWER(city) = LOWER('{city}')")
    if state:
        conditions.append(f"UPPER(state) = UPPER('{state}')")
    
    if conditions:
        query += " AND " + " AND ".join(conditions)
        query += " LIMIT 1"
    else:
        # No exact match possible, find nearest neighborhood
        query = f"""
        SELECT 
            neighborhood_name,
            city,
            state,
            population,
            median_age,
            median_income,
            primary_demographic,
            local_interests,
            key_landmarks,
            business_density,
            ST_DISTANCE(
                ST_GEOGPOINT(longitude, latitude),
                ST_GEOGPOINT({longitude}, {latitude})
            ) as distance_meters
        FROM `{PROJECT_ID}.{BIGQUERY_DATASET}.{NEIGHBORHOODS_TABLE}`
        ORDER BY distance_meters ASC
        LIMIT 1
        """
    
    try:
        query_job = bigquery_client.query(query)
        results = list(query_job.result())
        
        if not results:
            logger.warning("No demographic data found, using defaults")
            return {
                'neighborhood_name': neighborhood or 'Unknown',
                'city': city or 'Unknown',
                'state': state or 'Unknown',
                'primary_demographic': 'general population',
                'local_interests': ['community', 'local businesses'],
                'key_landmarks': [],
                'business_density': 'medium'
            }
        
        row = results[0]
        demographics = {
            'neighborhood_name': row.neighborhood_name,
            'city': row.city,
            'state': row.state,
            'population': row.population,
            'median_age': row.median_age,
            'median_income': row.median_income,
            'primary_demographic': row.primary_demographic,
            'local_interests': row.local_interests or [],
            'key_landmarks': row.key_landmarks or [],
            'business_density': row.business_density
        }
        
        logger.info(f"Demographics found: {demographics['primary_demographic']}")
        return demographics
        
    except Exception as e:
        logger.error(f"BigQuery query failed: {str(e)}")
        raise BigQueryError(f"Failed to query demographics: {str(e)}")


def generate_ad_content(
    demographics: Dict,
    business_type: str = "moving company"
) -> List[str]:
    """
    Use Gemini AI to generate contextual ad headlines.
    
    Args:
        demographics: Demographic data from BigQuery
        business_type: Type of business advertising
        
    Returns:
        List of generated ad headlines
        
    Raises:
        GeminiError: If generation fails
    """
    logger.info("Generating ad content with Gemini")
    
    # Construct detailed prompt
    interests = ", ".join(demographics.get('local_interests', [])[:3])
    landmarks = ", ".join(demographics.get('key_landmarks', [])[:2])
    
    prompt = f"""You are a creative advertising copywriter. Create witty, attention-grabbing billboard headlines.

Context:
- Location: {demographics['neighborhood_name']}, {demographics['city']}, {demographics['state']}
- Target Audience: {demographics['primary_demographic']}
- Local Interests: {interests}
- Nearby Landmarks: {landmarks}
- Business Type: {business_type}

Requirements:
- Maximum 10 words
- Witty and memorable
- Relevant to the local context
- Professional but engaging
- Include a clear call-to-action

Generate 3 different headline options. Format each on a new line starting with a number (1., 2., 3.).
"""
    
    try:
        start_time = time.time()
        response = gemini_model.generate_content(prompt)
        generation_time = int((time.time() - start_time) * 1000)
        
        if not response.text:
            raise GeminiError("Empty response from Gemini")
        
        # Parse the response to extract headlines
        headlines = []
        for line in response.text.strip().split('\n'):
            line = line.strip()
            # Remove numbering (1., 2., 3., etc.)
            if line and any(line.startswith(f"{i}.") for i in range(1, 10)):
                headline = line.split('.', 1)[1].strip()
                # Remove quotes if present
                headline = headline.strip('"\'')
                if headline:
                    headlines.append(headline)
        
        if not headlines:
            # Fallback if parsing fails
            headlines = [response.text.strip()]
        
        logger.info(f"Generated {len(headlines)} headlines in {generation_time}ms")
        return headlines, generation_time
        
    except Exception as e:
        logger.error(f"Gemini generation failed: {str(e)}")
        raise GeminiError(f"Failed to generate ad content: {str(e)}")


def log_ad_performance(
    truck_id: str,
    latitude: float,
    longitude: float,
    location_info: Dict,
    demographics: Dict,
    ad_content: str,
    prompt: str,
    generation_time: int
):
    """
    Log ad performance data to BigQuery for analytics.
    
    Args:
        truck_id: Unique truck identifier
        latitude: GPS latitude
        longitude: GPS longitude
        location_info: Location data from geocoding
        demographics: Demographic data
        ad_content: Generated ad headline
        prompt: Prompt used for generation
        generation_time: Time taken to generate (milliseconds)
    """
    logger.info("Logging ad performance to BigQuery")
    
    table_id = f"{PROJECT_ID}.{BIGQUERY_DATASET}.{AD_PERFORMANCE_TABLE}"
    
    rows_to_insert = [{
        'ad_id': str(uuid4()),
        'truck_id': truck_id,
        'timestamp': datetime.utcnow().isoformat(),
        'latitude': latitude,
        'longitude': longitude,
        'neighborhood_name': location_info.get('neighborhood'),
        'city': location_info.get('city'),
        'ad_content': ad_content,
        'prompt_used': prompt,
        'primary_demographic': demographics.get('primary_demographic'),
        'generation_time_ms': generation_time
    }]
    
    try:
        errors = bigquery_client.insert_rows_json(table_id, rows_to_insert)
        if errors:
            logger.error(f"BigQuery insert errors: {errors}")
        else:
            logger.info("Ad performance logged successfully")
    except Exception as e:
        logger.error(f"Failed to log ad performance: {str(e)}")


# =======================================================================================
# API Endpoints
# =======================================================================================

@app.route('/health', methods=['GET'])
def health_check():
    """Health check endpoint for Cloud Run"""
    return jsonify({
        'status': 'healthy',
        'timestamp': datetime.utcnow().isoformat(),
        'service': 'mobile-billboard',
        'version': '1.0.0'
    }), 200


@app.route('/generate', methods=['POST'])
def generate_ad():
    """
    Main endpoint to generate contextual advertising content.
    
    Expected JSON payload:
    {
        "truck_id": "TRUCK001",
        "latitude": 40.7128,
        "longitude": -74.0060,
        "business_type": "moving company"  # optional
    }
    """
    try:
        # Validate request
        data = request.get_json()
        if not data:
            return jsonify({'error': 'Invalid JSON payload'}), 400
        
        truck_id = data.get('truck_id')
        latitude = data.get('latitude')
        longitude = data.get('longitude')
        business_type = data.get('business_type', 'moving company')
        
        # Validate required fields
        if not all([truck_id, latitude, longitude]):
            return jsonify({
                'error': 'Missing required fields: truck_id, latitude, longitude'
            }), 400
        
        # Validate coordinates
        try:
            latitude = float(latitude)
            longitude = float(longitude)
            if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
                raise ValueError("Invalid coordinate range")
        except ValueError:
            return jsonify({'error': 'Invalid latitude or longitude values'}), 400
        
        logger.info(f"Processing request for truck {truck_id} at {latitude}, {longitude}")
        
        # Step 1: Reverse geocode to get location details
        location_info = reverse_geocode(latitude, longitude)
        
        # Step 2: Query BigQuery for demographic data
        demographics = get_neighborhood_demographics(
            neighborhood=location_info.get('neighborhood'),
            city=location_info.get('city'),
            state=location_info.get('state'),
            latitude=latitude,
            longitude=longitude
        )
        
        # Step 3: Generate ad content with Gemini
        headlines, generation_time = generate_ad_content(demographics, business_type)
        
        # Select the best headline (first one)
        best_headline = headlines[0] if headlines else "We're Here to Help!"
        
        # Step 4: Log performance data
        prompt_preview = f"Generate ad for {demographics['primary_demographic']} in {demographics['neighborhood_name']}"
        log_ad_performance(
            truck_id=truck_id,
            latitude=latitude,
            longitude=longitude,
            location_info=location_info,
            demographics=demographics,
            ad_content=best_headline,
            prompt=prompt_preview,
            generation_time=generation_time
        )
        
        # Return response
        response = {
            'success': True,
            'truck_id': truck_id,
            'location': {
                'latitude': latitude,
                'longitude': longitude,
                'neighborhood': location_info.get('neighborhood'),
                'city': location_info.get('city'),
                'state': location_info.get('state'),
                'formatted_address': location_info.get('formatted_address')
            },
            'demographics': {
                'primary_demographic': demographics.get('primary_demographic'),
                'local_interests': demographics.get('local_interests', []),
                'key_landmarks': demographics.get('key_landmarks', [])
            },
            'ad_content': {
                'selected_headline': best_headline,
                'alternative_headlines': headlines[1:] if len(headlines) > 1 else [],
                'generation_time_ms': generation_time
            },
            'timestamp': datetime.utcnow().isoformat()
        }
        
        logger.info(f"Successfully generated ad: {best_headline}")
        return jsonify(response), 200
        
    except GeocodeError as e:
        logger.error(f"Geocoding error: {str(e)}")
        return jsonify({
            'success': False,
            'error': 'geocoding_failed',
            'message': str(e)
        }), 503
        
    except BigQueryError as e:
        logger.error(f"BigQuery error: {str(e)}")
        return jsonify({
            'success': False,
            'error': 'database_error',
            'message': str(e)
        }), 503
        
    except GeminiError as e:
        logger.error(f"Gemini error: {str(e)}")
        return jsonify({
            'success': False,
            'error': 'ai_generation_failed',
            'message': str(e)
        }), 503
        
    except Exception as e:
        logger.error(f"Unexpected error: {str(e)}", exc_info=True)
        return jsonify({
            'success': False,
            'error': 'internal_error',
            'message': 'An unexpected error occurred'
        }), 500


@app.route('/neighborhood', methods=['GET'])
def get_neighborhood():
    """
    Get neighborhood information for given coordinates.
    Query params: latitude, longitude
    """
    try:
        latitude = float(request.args.get('latitude', 0))
        longitude = float(request.args.get('longitude', 0))
        
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            return jsonify({'error': 'Invalid coordinates'}), 400
        
        location_info = reverse_geocode(latitude, longitude)
        demographics = get_neighborhood_demographics(
            neighborhood=location_info.get('neighborhood'),
            city=location_info.get('city'),
            state=location_info.get('state'),
            latitude=latitude,
            longitude=longitude
        )
        
        return jsonify({
            'location': location_info,
            'demographics': demographics
        }), 200
        
    except Exception as e:
        logger.error(f"Error getting neighborhood: {str(e)}")
        return jsonify({'error': str(e)}), 500


@app.route('/metrics', methods=['GET'])
def metrics():
    """Get service metrics"""
    # This could be expanded to return Prometheus-style metrics
    return jsonify({
        'status': 'ok',
        'timestamp': datetime.utcnow().isoformat()
    }), 200


if __name__ == '__main__':
    # For local development only
    port = int(os.getenv('PORT', 8080))
    app.run(host='0.0.0.0', port=port, debug=False)